#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface VPNTunnelConfiguration : NSObject

@property (nonatomic, copy) NSArray<NSString *> *ipv4Addresses;
@property (nonatomic, copy) NSArray<NSString *> *ipv6Addresses;
@property (nonatomic, copy) NSArray<NSString *> *ipv4IncludedRoutes;
@property (nonatomic, copy) NSArray<NSString *> *ipv6IncludedRoutes;
@property (nonatomic, copy) NSArray<NSString *> *ipv4ExcludedRoutes;
@property (nonatomic, copy) NSArray<NSString *> *ipv6ExcludedRoutes;
@property (nonatomic, copy) NSArray<NSString *> *dnsServers;
@property (nonatomic, copy) NSArray<NSString *> *searchDomains;
@property (nonatomic, copy) NSString *remoteAddress;
@property (nonatomic, assign) NSInteger mtu;
@property (nonatomic, assign) BOOL routeAllIPv4;
@property (nonatomic, assign) BOOL routeAllIPv6;

@end

@protocol OpenVPNClientBridgeDelegate <NSObject>

- (int32_t)establishTunnelWithConfiguration:(VPNTunnelConfiguration *)configuration
                                      error:(NSError * _Nullable * _Nullable)error;
- (void)openVPNClientDidChangeState:(NSString *)state message:(nullable NSString *)message;

@end

@interface OpenVPNClientBridge : NSObject

- (instancetype)initWithDelegate:(id<OpenVPNClientBridgeDelegate>)delegate;
- (BOOL)startWithProfile:(NSString *)profile
                 account:(NSString *)account
                password:(NSString *)password
                   error:(NSError * _Nullable * _Nullable)error;
- (void)stop;
- (void)pause;
- (void)resume;
- (NSArray<NSNumber *> *)trafficStats;

@property (nonatomic, readonly, getter=isRunning) BOOL running;

@end

NS_ASSUME_NONNULL_END
