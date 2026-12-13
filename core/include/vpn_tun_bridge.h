#ifndef VPN_TUN_BRIDGE_H
#define VPN_TUN_BRIDGE_H

#include <string_view>

namespace vpn {

// Platform-owned tunnel setup used by platforms whose system VPN API must
// create or protect the tunnel resources (currently Android).
class TunBridge {
public:
    virtual ~TunBridge() = default;

    virtual void reset() = 0;
    virtual bool set_session_name(std::string_view name) = 0;
    virtual bool add_address(std::string_view address,
                             int prefix_length,
                             std::string_view gateway,
                             bool ipv6,
                             bool net30) = 0;
    virtual bool reroute_gateway(bool ipv4, bool ipv6, unsigned int flags) = 0;
    virtual bool add_route(std::string_view address,
                           int prefix_length,
                           int metric,
                           bool ipv6) = 0;
    virtual bool exclude_route(std::string_view address,
                               int prefix_length,
                               int metric,
                               bool ipv6) = 0;
    virtual bool add_dns_server(std::string_view address) = 0;
    virtual bool add_search_domain(std::string_view domain) = 0;
    virtual bool set_mtu(int mtu) = 0;
    virtual bool set_allow_family(int family, bool allow) = 0;
    virtual int establish() = 0;
    virtual void teardown(bool disconnect) = 0;
    virtual bool protect_socket(int socket) = 0;
};

}  // namespace vpn

#endif
