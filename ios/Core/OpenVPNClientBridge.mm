#import "OpenVPNClientBridge.h"

#include "client/ovpncli.hpp"

#include <atomic>
#include <memory>
#include <string>
#include <thread>
#include <utility>

@implementation VPNTunnelConfiguration

- (instancetype)init {
    self = [super init];
    if (self) {
        _ipv4Addresses = [NSMutableArray array];
        _ipv6Addresses = [NSMutableArray array];
        _ipv4IncludedRoutes = [NSMutableArray array];
        _ipv6IncludedRoutes = [NSMutableArray array];
        _ipv4ExcludedRoutes = [NSMutableArray array];
        _ipv6ExcludedRoutes = [NSMutableArray array];
        _dnsServers = [NSMutableArray array];
        _searchDomains = [NSMutableArray array];
        _remoteAddress = @"0.0.0.0";
    }
    return self;
}

@end

namespace {

NSString *ToNSString(const std::string &value) {
    return [[NSString alloc] initWithBytes:value.data()
                                    length:value.size()
                                  encoding:NSUTF8StringEncoding] ?: @"";
}

std::string ToStdString(NSString *value) {
    if (value == nil) {
        return {};
    }
    const char *utf8 = value.UTF8String;
    return utf8 ? std::string(utf8) : std::string();
}

NSString *CIDR(const std::string &address, int prefix_length) {
    return [NSString stringWithFormat:@"%s/%d", address.c_str(), prefix_length];
}

void AddString(NSArray<NSString *> *values, NSString *value) {
    if (value.length > 0 && ![values containsObject:value]) {
        [(NSMutableArray<NSString *> *)values addObject:value];
    }
}

class Client final : public openvpn::ClientAPI::OpenVPNClient {
public:
    explicit Client(id<OpenVPNClientBridgeDelegate> delegate) : delegate_(delegate) {}

    bool pause_on_connection_timeout() override {
        return false;
    }

    void event(const openvpn::ClientAPI::Event &event) override {
        if (event.error || event.fatal) {
            fatalReported_.store(true);
        }
        const std::string message = event.info.empty() ? event.name : event.info;
        notify(ToNSString(event.name), ToNSString(message));
    }

    void acc_event(const openvpn::ClientAPI::AppCustomControlMessageEvent &) override {}

    void log(const openvpn::ClientAPI::LogInfo &) override {}

    void external_pki_cert_request(openvpn::ClientAPI::ExternalPKICertRequest &request) override {
        request.error = true;
        request.errorText = "iOS 暂不支持外部 PKI 证书回调";
    }

    void external_pki_sign_request(openvpn::ClientAPI::ExternalPKISignRequest &request) override {
        request.error = true;
        request.errorText = "iOS 暂不支持外部 PKI 签名回调";
    }

    bool socket_protect(openvpn_io::detail::socket_type, std::string, bool) override {
        return true;
    }

    bool tun_builder_new() override {
        configuration_ = [VPNTunnelConfiguration new];
        return true;
    }

    bool tun_builder_set_layer(int layer) override {
        return layer == 0 || layer == 3;
    }

    bool tun_builder_set_remote_address(const std::string &address, bool) override {
        if (!address.empty()) {
            mutableConfiguration().remoteAddress = ToNSString(address);
        }
        return true;
    }

    bool tun_builder_add_address(const std::string &address,
                                 int prefix_length,
                                 const std::string &,
                                 bool ipv6,
                                 bool) override {
        if (ipv6) {
            AddString(mutableConfiguration().ipv6Addresses, CIDR(address, prefix_length));
        } else {
            AddString(mutableConfiguration().ipv4Addresses, CIDR(address, prefix_length));
        }
        return true;
    }

    bool tun_builder_set_route_metric_default(int) override {
        return true;
    }

    bool tun_builder_reroute_gw(bool ipv4, bool ipv6, unsigned int) override {
        mutableConfiguration().routeAllIPv4 = ipv4;
        mutableConfiguration().routeAllIPv6 = ipv6;
        return true;
    }

    bool tun_builder_add_route(const std::string &address,
                               int prefix_length,
                               int,
                               bool ipv6) override {
        if (ipv6) {
            AddString(mutableConfiguration().ipv6IncludedRoutes, CIDR(address, prefix_length));
        } else {
            AddString(mutableConfiguration().ipv4IncludedRoutes, CIDR(address, prefix_length));
        }
        return true;
    }

    bool tun_builder_exclude_route(const std::string &address,
                                   int prefix_length,
                                   int,
                                   bool ipv6) override {
        if (ipv6) {
            AddString(mutableConfiguration().ipv6ExcludedRoutes, CIDR(address, prefix_length));
        } else {
            AddString(mutableConfiguration().ipv4ExcludedRoutes, CIDR(address, prefix_length));
        }
        return true;
    }

    bool tun_builder_set_dns_options(const openvpn::DnsOptions &dns) override {
        NSMutableArray<NSString *> *servers = [NSMutableArray array];
        for (const auto &[priority, server] : dns.servers) {
            (void)priority;
            for (const auto &address : server.addresses) {
                AddString(servers, ToNSString(address.address));
            }
        }
        for (const auto &domain : dns.search_domains) {
            AddString(mutableConfiguration().searchDomains, ToNSString(domain.domain));
        }
        mutableConfiguration().dnsServers = servers;
        return true;
    }

    bool tun_builder_set_mtu(int mtu) override {
        mutableConfiguration().mtu = mtu;
        return true;
    }

    bool tun_builder_set_session_name(const std::string &) override {
        return true;
    }

    bool tun_builder_add_proxy_bypass(const std::string &) override {
        return true;
    }

    bool tun_builder_set_proxy_auto_config_url(const std::string &) override {
        return true;
    }

    bool tun_builder_set_proxy_http(const std::string &, int) override {
        return true;
    }

    bool tun_builder_set_proxy_https(const std::string &, int) override {
        return true;
    }

    bool tun_builder_add_wins_server(const std::string &) override {
        return true;
    }

    bool tun_builder_set_allow_family(int, bool) override {
        return true;
    }

    bool tun_builder_set_allow_local_dns(bool) override {
        return true;
    }

    bool tun_builder_persist() override {
        return false;
    }

    int tun_builder_establish() override {
        if (!configuration_) {
            return -1;
        }
        NSError *error = nil;
        id<OpenVPNClientBridgeDelegate> delegate = delegate_;
        if (!delegate) {
            return -1;
        }
        int32_t fileDescriptor = [delegate establishTunnelWithConfiguration:configuration_
                                                                      error:&error];
        if (fileDescriptor < 0) {
            notify(@"FATAL_ERROR",
                   error.localizedDescription ?: @"无法建立 iOS 隧道");
        }
        return fileDescriptor;
    }

    void tun_builder_teardown(bool) override {
        configuration_ = nil;
    }

    void reportFailure(const std::string &message) {
        notify(@"FATAL_ERROR", ToNSString(message));
    }

    void reportDisconnected(const std::string &message) {
        notify(@"DISCONNECTED", ToNSString(message));
    }

    void resetFatal() {
        fatalReported_.store(false);
    }

    bool fatalReported() const {
        return fatalReported_.load();
    }

private:
    VPNTunnelConfiguration *mutableConfiguration() {
        if (!configuration_) {
            configuration_ = [VPNTunnelConfiguration new];
        }
        return configuration_;
    }

    void notify(NSString *state, NSString *message) {
        id<OpenVPNClientBridgeDelegate> delegate = delegate_;
        if (!delegate) {
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [delegate openVPNClientDidChangeState:state message:message];
        });
    }

    __weak id<OpenVPNClientBridgeDelegate> delegate_;
    VPNTunnelConfiguration *configuration_ = nil;
    std::atomic<bool> fatalReported_{false};
};

}  // namespace

@interface OpenVPNClientBridge () {
    std::unique_ptr<Client> _client;
    std::thread _worker;
    std::shared_ptr<std::atomic<bool>> _running;
    std::shared_ptr<std::atomic<bool>> _stopRequested;
}

@property (nonatomic, weak) id<OpenVPNClientBridgeDelegate> delegate;

@end

@implementation OpenVPNClientBridge

- (instancetype)initWithDelegate:(id<OpenVPNClientBridgeDelegate>)delegate {
    self = [super init];
    if (self) {
        _delegate = delegate;
        _client = std::make_unique<Client>(delegate);
        _running = std::make_shared<std::atomic<bool>>(false);
        _stopRequested = std::make_shared<std::atomic<bool>>(false);
    }
    return self;
}

- (void)dealloc {
    [self stop];
}

- (BOOL)isRunning {
    return _running->load();
}

- (BOOL)startWithProfile:(NSString *)profile
                 account:(NSString *)account
                password:(NSString *)password
                   error:(NSError * _Nullable * _Nullable)error {
    if (_running->load()) {
        if (error) {
            *error = [NSError errorWithDomain:@"OpenVPNiOS"
                                         code: 2
                                     userInfo:@{NSLocalizedDescriptionKey: @"VPN 会话已经在运行"}];
        }
        return NO;
    }
    if (_worker.joinable()) {
        _worker.join();
    }

    openvpn::ClientAPI::Config config;
    config.content = profile.UTF8String ?: "";
    config.connTimeout = 30;
    config.retryOnAuthFailed = false;
    config.clockTickMS = 1000;

    const auto evaluation = _client->eval_config(config);
    if (evaluation.error) {
        if (error) {
            *error = [NSError errorWithDomain:@"OpenVPNiOS"
                                         code: 3
                                     userInfo:@{
                                         NSLocalizedDescriptionKey:
                                             ToNSString(evaluation.message.empty()
                                                            ? "OpenVPN 配置无效"
                                                            : evaluation.message)
                                     }];
        }
        return NO;
    }

    openvpn::ClientAPI::ProvideCreds credentials;
    credentials.username = ToStdString(account);
    credentials.password = ToStdString(password);
    const auto status = _client->provide_creds(credentials);
    if (status.error) {
        if (error) {
            *error = [NSError errorWithDomain:@"OpenVPNiOS"
                                         code: 4
                                     userInfo:@{NSLocalizedDescriptionKey: ToNSString(status.message)}];
        }
        return NO;
    }

    _running->store(true);
    _stopRequested->store(false);
    Client *client = _client.get();
    client->resetFatal();
    auto running = _running;
    auto stopRequested = _stopRequested;
    _worker = std::thread([client, running, stopRequested] {
        const auto result = client->connect();
        running->store(false);
        if (!stopRequested->load()) {
            if (result.error && !client->fatalReported()) {
                client->reportFailure(result.message);
            } else if (!result.error) {
                client->reportDisconnected(result.message);
            }
        }
    });
    return YES;
}

- (void)stop {
    _stopRequested->store(true);
    if (_client) {
        _client->stop();
    }
    if (_worker.joinable()) {
        _worker.join();
    }
    _running->store(false);
}

- (void)pause {
    if (_client && _running->load()) {
        _client->pause("iOS 系统暂停");
    }
}

- (void)resume {
    if (_client && _running->load()) {
        _client->resume();
    }
}

- (NSArray<NSNumber *> *)trafficStats {
    if (!_client) {
        return @[@0, @0];
    }
    const auto stats = _client->transport_stats();
    return @[@((long long)stats.bytesIn), @((long long)stats.bytesOut)];
}

@end
