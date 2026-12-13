#include <jni.h>

#include <android/log.h>

#include <atomic>
#include <memory>
#include <mutex>
#include <string>

#include "android_tun_bridge.h"
#include "openvpn3_engine.h"
#include "vpn_security.h"

namespace {

JavaVM* g_vm = nullptr;

constexpr const char* kLogTag = "OpenVPNAndroid";

constexpr jint kStateIdle = 0;
constexpr jint kStateConnecting = 1;
constexpr jint kStateConnected = 2;
constexpr jint kStateFailed = 3;
constexpr jint kStateDisconnected = 4;

struct AndroidSession {
    std::unique_ptr<vpn::OpenVPN3Engine> engine;
    std::unique_ptr<vpn::OpenVPN3Session> session;
    std::shared_ptr<vpn::android::AndroidTunBridge> bridge;
    std::atomic<jint> state{kStateIdle};
    std::mutex error_mutex;
    std::string error;

    void set_error(const std::string& text) {
        const std::string redacted = vpn::redactSecrets(text);
        std::lock_guard<std::mutex> lock(error_mutex);
        error = redacted.size() > 2048 ? redacted.substr(0, 2048) : redacted;
    }

    std::string last_error() {
        std::lock_guard<std::mutex> lock(error_mutex);
        return error;
    }
};

AndroidSession* session_from_handle(jlong handle) {
    return reinterpret_cast<AndroidSession*>(handle);
}

std::string to_string(JNIEnv* env, jstring value) {
    if (value == nullptr) return {};
    const char* chars = env->GetStringUTFChars(value, nullptr);
    if (chars == nullptr) return {};
    std::string result(chars);
    env->ReleaseStringUTFChars(value, chars);
    return result;
}

void on_event(AndroidSession* session, const vpn::EngineEvent& event) {
    if (session == nullptr) return;
    __android_log_print(ANDROID_LOG_INFO, kLogTag, "event %s%s: %s",
                        event.name.c_str(),
                        event.error || event.fatal ? " (error)" : "",
                        vpn::redactSecrets(event.info).c_str());
    if (event.name == "CONNECTED") {
        session->state.store(kStateConnected);
        return;
    }
    if (event.error || event.fatal || event.name == "FATAL_ERROR" ||
        event.name == "AUTH_FAILED" || event.name == "TUN_SETUP_FAILED") {
        session->state.store(kStateFailed);
        session->set_error(event.info.empty() ? event.name : event.info);
        return;
    }
    if (event.name == "DISCONNECTED") {
        if (session->state.load() != kStateFailed) {
            session->state.store(kStateDisconnected);
        }
        return;
    }
    if (event.name == "CONNECTING" || event.name == "RECONNECTING" ||
        event.name == "RESOLVE" || event.name == "AUTH" ||
        event.name == "GET_CONFIG" || event.name == "WAIT" ||
        event.name == "PAUSE") {
        session->state.store(kStateConnecting);
    }
}

}  // namespace

extern "C" JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM* vm, void*) {
    g_vm = vm;
    return JNI_VERSION_1_6;
}

extern "C" JNIEXPORT jlong JNICALL
Java_com_flyu518_openvpn_NativeEngine_nativeCreate(JNIEnv* env,
                                                    jclass,
                                                    jobject bridge_object) {
    if (g_vm == nullptr || bridge_object == nullptr) return 0;
    try {
        auto holder = std::make_unique<AndroidSession>();
        holder->bridge = std::make_shared<vpn::android::AndroidTunBridge>(
            g_vm, env, bridge_object);
        holder->engine = std::make_unique<vpn::OpenVPN3Engine>();
        AndroidSession* raw = holder.get();
        holder->session = holder->engine->createSession(
            "android", [raw](const vpn::EngineEvent& event) {
                on_event(raw, event);
            });
        if (!holder->session) return 0;
        holder->session->setTunBridge(holder->bridge);
        return reinterpret_cast<jlong>(holder.release());
    } catch (...) {
        return 0;
    }
}

extern "C" JNIEXPORT jboolean JNICALL
Java_com_flyu518_openvpn_NativeEngine_nativeConnect(
    JNIEnv* env,
    jclass,
    jlong handle,
    jstring profile,
    jstring username,
    jstring password) {
    AndroidSession* holder = session_from_handle(handle);
    if (holder == nullptr || holder->session == nullptr) return JNI_FALSE;
    holder->state.store(kStateConnecting);
    try {
        const auto profile_eval = holder->session->setProfile(
            to_string(env, profile));
        if (!profile_eval.ok) {
            __android_log_print(ANDROID_LOG_WARN, kLogTag,
                                "profile rejected: %s",
                                vpn::redactSecrets(profile_eval.message).c_str());
            holder->state.store(kStateFailed);
            holder->set_error(profile_eval.message.empty()
                                  ? "OpenVPN profile rejected"
                                  : profile_eval.message);
            return JNI_FALSE;
        }
        vpn::EngineCredentials credentials;
        credentials.username = to_string(env, username);
        credentials.password = to_string(env, password);
        if (!holder->session->setCredentials(credentials)) {
            holder->state.store(kStateFailed);
            holder->set_error("OpenVPN credentials were rejected");
            return JNI_FALSE;
        }
        if (!holder->session->connect()) {
            holder->state.store(kStateFailed);
            holder->set_error("OpenVPN worker could not start");
            return JNI_FALSE;
        }
        return JNI_TRUE;
    } catch (const std::exception& error) {
        holder->state.store(kStateFailed);
        holder->set_error(error.what());
        return JNI_FALSE;
    } catch (...) {
        holder->state.store(kStateFailed);
        holder->set_error("OpenVPN native failure");
        return JNI_FALSE;
    }
}

extern "C" JNIEXPORT void JNICALL
Java_com_flyu518_openvpn_NativeEngine_nativeDisconnect(JNIEnv*, jclass,
                                                        jlong handle) {
    AndroidSession* holder = session_from_handle(handle);
    if (holder == nullptr || holder->session == nullptr) return;
    try {
        holder->session->stop();
        if (holder->state.load() != kStateFailed) {
            holder->state.store(kStateDisconnected);
        }
    } catch (const std::exception& error) {
        holder->state.store(kStateFailed);
        holder->set_error(error.what());
    } catch (...) {
        holder->state.store(kStateFailed);
        holder->set_error("OpenVPN native disconnect failure");
    }
}

extern "C" JNIEXPORT jint JNICALL
Java_com_flyu518_openvpn_NativeEngine_nativeState(JNIEnv*, jclass,
                                                   jlong handle) {
    AndroidSession* holder = session_from_handle(handle);
    return holder == nullptr ? kStateIdle : holder->state.load();
}

extern "C" JNIEXPORT jstring JNICALL
Java_com_flyu518_openvpn_NativeEngine_nativeLastError(JNIEnv* env,
                                                       jclass,
                                                       jlong handle) {
    AndroidSession* holder = session_from_handle(handle);
    if (holder == nullptr) return env->NewStringUTF("");
    return env->NewStringUTF(holder->last_error().c_str());
}

extern "C" JNIEXPORT jlongArray JNICALL
Java_com_flyu518_openvpn_NativeEngine_nativeStats(JNIEnv* env,
                                                   jclass,
                                                   jlong handle) {
    AndroidSession* holder = session_from_handle(handle);
    jlong values[2] = {0, 0};
    if (holder != nullptr && holder->session != nullptr) {
        try {
            const auto stats = holder->session->trafficStats();
            values[0] = stats.bytes_in;
            values[1] = stats.bytes_out;
        } catch (...) {
        }
    }
    jlongArray result = env->NewLongArray(2);
    if (result != nullptr) {
        env->SetLongArrayRegion(result, 0, 2, values);
    }
    return result;
}

extern "C" JNIEXPORT void JNICALL
Java_com_flyu518_openvpn_NativeEngine_nativeDestroy(JNIEnv*, jclass,
                                                     jlong handle) {
    AndroidSession* holder = session_from_handle(handle);
    if (holder == nullptr) return;
    try {
        if (holder->session) holder->session->stop();
    } catch (...) {
    }
    delete holder;
}
