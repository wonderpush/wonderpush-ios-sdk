//
//  WPRequestVaultTests.m
//  WonderPushExampleTests
//
// Unit tests for the bounds of WPRequestVault: at most 100 persisted requests (oldest dropped first)
// and requests older than 4 weeks are dropped.

#import <XCTest/XCTest.h>
#import "WPRequestVault.h"

static NSString * const kTestKey = @"__wonderpush_request_vault_unittest";
static const NSTimeInterval kWeek = 7 * 24 * 60 * 60;

// Executor that never completes requests, so that they stay in the vault
@interface WPRequestVaultTestExecutor : NSObject <WPRequestExecutor>
@end
@implementation WPRequestVaultTestExecutor
- (void)executeRequest:(WPRequest *)request {}
@end

@interface WPRequestVaultTests : XCTestCase
@end

@implementation WPRequestVaultTests {
    WPRequestVaultTestExecutor *_executor;
}

- (void)setUp {
    _executor = [WPRequestVaultTestExecutor new];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kTestKey];
}

- (void)tearDown {
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kTestKey];
}

- (NSDictionary *)entryWithId:(NSString *)requestId ageInSeconds:(NSNumber *)age {
    NSMutableDictionary *entry = [@{
        @"requestId": requestId, @"userId": [NSNull null], @"method": @"POST",
        @"resource": @"events", @"params": @{@"body": @{@"type": @"t"}},
    } mutableCopy];
    if (age) entry[@"vaultAddedAt"] = @(([[NSDate date] timeIntervalSince1970] - age.doubleValue) * 1000);
    return entry;
}

- (void)seed:(NSArray *)entries {
    NSData *data = [NSJSONSerialization dataWithJSONObject:entries options:0 error:nil];
    [[NSUserDefaults standardUserDefaults] setObject:data forKey:kTestKey];
}

- (NSArray<NSDictionary *> *)persisted {
    NSData *data = [[NSUserDefaults standardUserDefaults] dataForKey:kTestKey];
    if (!data) return @[];
    return [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
}

- (WPRequestVault *)newVault {
    return [[WPRequestVault alloc] initWithRequestExecutor:_executor userDefaultsKey:kTestKey];
}

- (void)testAddingBeyondCapKeepsNewest100 {
    WPRequestVault *vault = [self newVault];
    NSMutableArray *ids = [NSMutableArray new];
    for (int i = 0; i < 150; i++) {
        WPRequest *request = [WPRequest new];
        request.method = @"POST";
        request.resource = @"events";
        request.params = @{};
        [ids addObject:[request toJSON][@"requestId"]];
        [vault add:request];
    }
    NSArray *persisted = [self persisted];
    XCTAssertEqual(persisted.count, 100u);
    XCTAssertEqualObjects(persisted.firstObject[@"requestId"], ids[50]);
    XCTAssertEqualObjects(persisted.lastObject[@"requestId"], ids[149]);
    XCTAssertNotNil(persisted.lastObject[@"vaultAddedAt"]);
}

- (void)testRestoreTrimsOversizedVault {
    NSMutableArray *entries = [NSMutableArray new];
    for (int i = 0; i < 300; i++) [entries addObject:[self entryWithId:[NSString stringWithFormat:@"r%d", i] ageInSeconds:@(60)]];
    [self seed:entries];
    [[self newVault] restoreQueue];
    NSArray *persisted = [self persisted];
    XCTAssertEqual(persisted.count, 100u);
    XCTAssertEqualObjects(persisted.firstObject[@"requestId"], @"r200");
    XCTAssertEqualObjects(persisted.lastObject[@"requestId"], @"r299");
}

- (void)testRestoreDropsRequestsOlderThanFourWeeks {
    [self seed:@[
        [self entryWithId:@"old" ageInSeconds:@(4 * kWeek + 60)],
        [self entryWithId:@"recent" ageInSeconds:@(3 * kWeek)],
    ]];
    [[self newVault] restoreQueue];
    NSArray *persisted = [self persisted];
    XCTAssertEqual(persisted.count, 1u);
    XCTAssertEqualObjects(persisted.firstObject[@"requestId"], @"recent");
}

- (void)testRestoreDatesLegacyEntriesWithoutDroppingThem {
    [self seed:@[[self entryWithId:@"legacy" ageInSeconds:nil]]];
    [[self newVault] restoreQueue];
    NSArray *persisted = [self persisted];
    XCTAssertEqual(persisted.count, 1u);
    XCTAssertEqualObjects(persisted.firstObject[@"requestId"], @"legacy");
    NSNumber *addedAt = persisted.firstObject[@"vaultAddedAt"];
    XCTAssertNotNil(addedAt);
    XCTAssertEqualWithAccuracy(addedAt.doubleValue / 1000, [[NSDate date] timeIntervalSince1970], 5);
}

- (void)testAddDropsExpiredEntries {
    WPRequestVault *vault = [self newVault];
    [self seed:@[[self entryWithId:@"old" ageInSeconds:@(5 * kWeek)]]];
    WPRequest *request = [WPRequest new];
    request.method = @"POST";
    request.resource = @"events";
    request.params = @{};
    [vault add:request];
    NSArray *persisted = [self persisted];
    XCTAssertEqual(persisted.count, 1u);
    XCTAssertEqualObjects(persisted.firstObject[@"requestId"], [request toJSON][@"requestId"]);
}

@end
