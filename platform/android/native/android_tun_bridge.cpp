#include "android_tun_bridge.h"

#include <android/log.h>

namespace vpn::android {
namespace {

constexpr const char* kLogTag = "OpenVPNAndroid";

}  // namespace

AndroidTunBridge::AndroidTunBridge(JavaVM* vm, JNIEnv* env, jobject object)
    : vm_(vm),
      object_(env->NewGlobalRef(object)),
      reset_(nullptr),
      set_session_name_(nullptr),
      add_address_(nullptr),
      add_route_(nullptr),
      add_dns_server_(nullptr),
      add_search_domain_(nullptr),
      set_mtu_(nullptr),
      set_allow_family_(nullptr),
      establish_(nullptr),
      teardown_(nullptr),
      protect_socket_(nullptr) {
    if (object_ == nullptr) return;
    jclass cls = env->GetObjectClass(object_);
    reset_ = env->GetMethodID(cls, "reset", "()V");
    set_session_name_ = env->GetMethodID(
        cls, "setSessionName", "(Ljava/lang/String;)Z");
    add_address_ = env->GetMethodID(
        cls, "addAddress", "(Ljava/lang/String;ILjava/lang/String;ZZ)Z");
    add_route_ = env->GetMethodID(
        cls, "addRoute", "(Ljava/lang/String;IZZ)Z");
    add_dns_server_ = env->GetMethodID(
        cls, "addDnsServer", "(Ljava/lang/String;)Z");
    add_search_domain_ = env->GetMethodID(
        cls, "addSearchDomain", "(Ljava/lang/String;)Z");
    set_mtu_ = env->GetMethodID(cls, "setMtu", "(I)Z");
    set_allow_family_ = env->GetMethodID(
        cls, "setAllowFamily", "(IZ)Z");
    establish_ = env->GetMethodID(cls, "establish", "()I");
    teardown_ = env->GetMethodID(cls, "teardown", "(Z)V");
    protect_socket_ = env->GetMethodID(cls, "protect", "(I)Z");
    if (env->ExceptionCheck()) {
        env->ExceptionDescribe();
        env->ExceptionClear();
        __android_log_print(ANDROID_LOG_ERROR, kLogTag,
                            "AndroidTunBridge method lookup failed");
    }
}

AndroidTunBridge::~AndroidTunBridge() {
    if (object_ == nullptr || vm_ == nullptr) return;
    bool attached = false;
    JNIEnv* env = attach(&attached);
    if (env != nullptr) env->DeleteGlobalRef(object_);
    detach(attached);
}

JNIEnv* AndroidTunBridge::attach(bool* attached) {
    *attached = false;
    if (vm_ == nullptr) return nullptr;
    JNIEnv* env = nullptr;
    const jint status = vm_->GetEnv(reinterpret_cast<void**>(&env),
                                    JNI_VERSION_1_6);
    if (status == JNI_OK) return env;
    JavaVMAttachArgs args{};
    args.version = JNI_VERSION_1_6;
    args.name = const_cast<char*>("openvpn-tun");
    args.group = nullptr;
    if (vm_->AttachCurrentThread(&env, &args) != JNI_OK) return nullptr;
    *attached = true;
    return env;
}

void AndroidTunBridge::detach(bool attached) {
    if (attached && vm_ != nullptr) vm_->DetachCurrentThread();
}

void AndroidTunBridge::clear_exception(JNIEnv* env, const char* method) const {
    if (!env->ExceptionCheck()) return;
    env->ExceptionDescribe();
    env->ExceptionClear();
    __android_log_print(ANDROID_LOG_ERROR, kLogTag,
                        "AndroidTunBridge::%s threw", method);
}

void AndroidTunBridge::reset() {
    if (object_ == nullptr || reset_ == nullptr) return;
    std::lock_guard<std::mutex> lock(call_mutex_);
    bool attached = false;
    JNIEnv* env = attach(&attached);
    if (env != nullptr) {
        env->CallVoidMethod(object_, reset_);
        clear_exception(env, "reset");
    }
    detach(attached);
}

bool AndroidTunBridge::set_session_name(std::string_view name) {
    if (object_ == nullptr || set_session_name_ == nullptr) return false;
    std::lock_guard<std::mutex> lock(call_mutex_);
    bool attached = false;
    JNIEnv* env = attach(&attached);
    if (env == nullptr) return false;
    jstring value = env->NewStringUTF(std::string(name).c_str());
    const jboolean result = env->CallBooleanMethod(object_, set_session_name_, value);
    env->DeleteLocalRef(value);
    clear_exception(env, "setSessionName");
    detach(attached);
    return result == JNI_TRUE;
}

bool AndroidTunBridge::add_address(std::string_view address,
                                   int prefix_length,
                                   std::string_view gateway,
                                   bool ipv6,
                                   bool net30) {
    if (object_ == nullptr || add_address_ == nullptr) return false;
    std::lock_guard<std::mutex> lock(call_mutex_);
    bool attached = false;
    JNIEnv* env = attach(&attached);
    if (env == nullptr) return false;
    jstring address_value = env->NewStringUTF(std::string(address).c_str());
    jstring gateway_value = env->NewStringUTF(std::string(gateway).c_str());
    const jboolean result = env->CallBooleanMethod(
        object_, add_address_, address_value, prefix_length, gateway_value,
        ipv6, net30);
    env->DeleteLocalRef(address_value);
    env->DeleteLocalRef(gateway_value);
    clear_exception(env, "addAddress");
    detach(attached);
    return result == JNI_TRUE;
}

bool AndroidTunBridge::reroute_gateway(bool ipv4,
                                       bool ipv6,
                                       unsigned int) {
    return (!ipv4 || add_route("0.0.0.0", 0, 0, false)) &&
           (!ipv6 || add_route("::", 0, 0, true));
}

bool AndroidTunBridge::add_route(std::string_view address,
                                 int prefix_length,
                                 int metric,
                                 bool ipv6) {
    (void)metric;
    if (object_ == nullptr || add_route_ == nullptr) return false;
    std::lock_guard<std::mutex> lock(call_mutex_);
    bool attached = false;
    JNIEnv* env = attach(&attached);
    if (env == nullptr) return false;
    jstring value = env->NewStringUTF(std::string(address).c_str());
    const jboolean result = env->CallBooleanMethod(
        object_, add_route_, value, prefix_length, ipv6, false);
    env->DeleteLocalRef(value);
    clear_exception(env, "addRoute");
    detach(attached);
    return result == JNI_TRUE;
}

bool AndroidTunBridge::exclude_route(std::string_view address,
                                     int prefix_length,
                                     int metric,
                                     bool ipv6) {
    (void)metric;
    if (object_ == nullptr || add_route_ == nullptr) return false;
    std::lock_guard<std::mutex> lock(call_mutex_);
    bool attached = false;
    JNIEnv* env = attach(&attached);
    if (env == nullptr) return false;
    jstring value = env->NewStringUTF(std::string(address).c_str());
    const jboolean result = env->CallBooleanMethod(
        object_, add_route_, value, prefix_length, ipv6, true);
    env->DeleteLocalRef(value);
    clear_exception(env, "excludeRoute");
    detach(attached);
    return result == JNI_TRUE;
}

bool AndroidTunBridge::add_dns_server(std::string_view address) {
    if (object_ == nullptr || add_dns_server_ == nullptr) return false;
    std::lock_guard<std::mutex> lock(call_mutex_);
    bool attached = false;
    JNIEnv* env = attach(&attached);
    if (env == nullptr) return false;
    jstring value = env->NewStringUTF(std::string(address).c_str());
    const jboolean result = env->CallBooleanMethod(
        object_, add_dns_server_, value);
    env->DeleteLocalRef(value);
    clear_exception(env, "addDnsServer");
    detach(attached);
    return result == JNI_TRUE;
}

bool AndroidTunBridge::add_search_domain(std::string_view domain) {
    if (object_ == nullptr || add_search_domain_ == nullptr) return false;
    std::lock_guard<std::mutex> lock(call_mutex_);
    bool attached = false;
    JNIEnv* env = attach(&attached);
    if (env == nullptr) return false;
    jstring value = env->NewStringUTF(std::string(domain).c_str());
    const jboolean result = env->CallBooleanMethod(
        object_, add_search_domain_, value);
    env->DeleteLocalRef(value);
    clear_exception(env, "addSearchDomain");
    detach(attached);
    return result == JNI_TRUE;
}

bool AndroidTunBridge::set_mtu(int mtu) {
    if (object_ == nullptr || set_mtu_ == nullptr) return false;
    std::lock_guard<std::mutex> lock(call_mutex_);
    bool attached = false;
    JNIEnv* env = attach(&attached);
    if (env == nullptr) return false;
    const jboolean result = env->CallBooleanMethod(object_, set_mtu_, mtu);
    clear_exception(env, "setMtu");
    detach(attached);
    return result == JNI_TRUE;
}

bool AndroidTunBridge::set_allow_family(int family, bool allow) {
    if (object_ == nullptr || set_allow_family_ == nullptr) return false;
    std::lock_guard<std::mutex> lock(call_mutex_);
    bool attached = false;
    JNIEnv* env = attach(&attached);
    if (env == nullptr) return false;
    const jboolean result = env->CallBooleanMethod(
        object_, set_allow_family_, family, allow);
    clear_exception(env, "setAllowFamily");
    detach(attached);
    return result == JNI_TRUE;
}

int AndroidTunBridge::establish() {
    if (object_ == nullptr || establish_ == nullptr) return -1;
    std::lock_guard<std::mutex> lock(call_mutex_);
    bool attached = false;
    JNIEnv* env = attach(&attached);
    if (env == nullptr) return -1;
    const jint result = env->CallIntMethod(object_, establish_);
    clear_exception(env, "establish");
    detach(attached);
    return result;
}

void AndroidTunBridge::teardown(bool disconnect) {
    if (object_ == nullptr || teardown_ == nullptr) return;
    std::lock_guard<std::mutex> lock(call_mutex_);
    bool attached = false;
    JNIEnv* env = attach(&attached);
    if (env != nullptr) {
        env->CallVoidMethod(object_, teardown_, disconnect);
        clear_exception(env, "teardown");
    }
    detach(attached);
}

bool AndroidTunBridge::protect_socket(int socket) {
    if (object_ == nullptr || protect_socket_ == nullptr) return false;
    std::lock_guard<std::mutex> lock(call_mutex_);
    bool attached = false;
    JNIEnv* env = attach(&attached);
    if (env == nullptr) return false;
    const jboolean result = env->CallBooleanMethod(
        object_, protect_socket_, socket);
    clear_exception(env, "protect");
    detach(attached);
    return result == JNI_TRUE;
}

}  // namespace vpn::android
