#ifndef VPN_ANDROID_TUN_BRIDGE_H
#define VPN_ANDROID_TUN_BRIDGE_H

#include <jni.h>

#include <mutex>
#include <string>

#include "vpn_tun_bridge.h"

namespace vpn::android {

class AndroidTunBridge final : public TunBridge {
public:
    AndroidTunBridge(JavaVM* vm, JNIEnv* env, jobject object);
    ~AndroidTunBridge() override;

    void reset() override;
    bool set_session_name(std::string_view name) override;
    bool add_address(std::string_view address,
                     int prefix_length,
                     std::string_view gateway,
                     bool ipv6,
                     bool net30) override;
    bool reroute_gateway(bool ipv4, bool ipv6, unsigned int flags) override;
    bool add_route(std::string_view address,
                   int prefix_length,
                   int metric,
                   bool ipv6) override;
    bool exclude_route(std::string_view address,
                       int prefix_length,
                       int metric,
                       bool ipv6) override;
    bool add_dns_server(std::string_view address) override;
    bool add_search_domain(std::string_view domain) override;
    bool set_mtu(int mtu) override;
    bool set_allow_family(int family, bool allow) override;
    int establish() override;
    void teardown(bool disconnect) override;
    bool protect_socket(int socket) override;

private:
    JNIEnv* attach(bool* attached);
    void detach(bool attached);
    void clear_exception(JNIEnv* env, const char* method) const;

    JavaVM* vm_;
    jobject object_;
    jmethodID reset_;
    jmethodID set_session_name_;
    jmethodID add_address_;
    jmethodID add_route_;
    jmethodID add_dns_server_;
    jmethodID add_search_domain_;
    jmethodID set_mtu_;
    jmethodID set_allow_family_;
    jmethodID establish_;
    jmethodID teardown_;
    jmethodID protect_socket_;
    std::mutex call_mutex_;
};

}  // namespace vpn::android

#endif
