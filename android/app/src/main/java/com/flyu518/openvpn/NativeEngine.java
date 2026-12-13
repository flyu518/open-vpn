package com.flyu518.openvpn;

public final class NativeEngine implements AutoCloseable {
    public static final int STATE_IDLE = 0;
    public static final int STATE_CONNECTING = 1;
    public static final int STATE_CONNECTED = 2;
    public static final int STATE_FAILED = 3;
    public static final int STATE_DISCONNECTED = 4;

    static {
        System.loadLibrary("openvpn_android");
    }

    private long handle;

    public NativeEngine(Object tunBridge) {
        handle = nativeCreate(tunBridge);
    }

    public synchronized boolean connect(String profile,
                                        String username,
                                        String password) {
        if (handle == 0) return false;
        return nativeConnect(handle, profile, username, password);
    }

    public synchronized void disconnect() {
        if (handle != 0) nativeDisconnect(handle);
    }

    public synchronized int state() {
        return handle == 0 ? STATE_IDLE : nativeState(handle);
    }

    public synchronized String lastError() {
        if (handle == 0) return "";
        final String error = nativeLastError(handle);
        return error == null ? "" : error;
    }

    public synchronized long[] stats() {
        if (handle == 0) return new long[] {0, 0};
        final long[] result = nativeStats(handle);
        return result == null ? new long[] {0, 0} : result;
    }

    @Override
    public synchronized void close() {
        if (handle == 0) return;
        final long current = handle;
        handle = 0;
        nativeDestroy(current);
    }

    private static native long nativeCreate(Object tunBridge);
    private static native boolean nativeConnect(long handle,
                                                String profile,
                                                String username,
                                                String password);
    private static native void nativeDisconnect(long handle);
    private static native int nativeState(long handle);
    private static native String nativeLastError(long handle);
    private static native long[] nativeStats(long handle);
    private static native void nativeDestroy(long handle);
}
