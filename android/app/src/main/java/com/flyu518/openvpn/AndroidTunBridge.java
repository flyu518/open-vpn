package com.flyu518.openvpn;

import android.net.IpPrefix;
import android.net.VpnService;
import android.os.Build;
import android.os.ParcelFileDescriptor;
import android.system.OsConstants;
import android.util.Log;

import java.net.InetAddress;
import java.util.HashSet;
import java.util.Set;

public final class AndroidTunBridge {
    private final VpnService service;
    private final Set<String> routes = new HashSet<>();
    private final Set<String> dnsServers = new HashSet<>();
    private final Set<String> searchDomains = new HashSet<>();
    private VpnService.Builder builder;
    private boolean ipv4Allowed = true;
    private boolean ipv6Allowed = true;

    public AndroidTunBridge(VpnService service) {
        this.service = service;
        reset();
    }

    public synchronized void reset() {
        routes.clear();
        dnsServers.clear();
        searchDomains.clear();
        ipv4Allowed = true;
        ipv6Allowed = true;
        builder = service.new Builder();
        builder.setSession("OpenVPN");
        builder.setMtu(1500);
        builder.setBlocking(false);
        try {
            builder.addDisallowedApplication(service.getPackageName());
        } catch (Exception ignored) {
        }
    }

    public synchronized boolean setSessionName(String name) {
        if (builder == null) return false;
        builder.setSession(name == null || name.isEmpty() ? "OpenVPN" : name);
        return true;
    }

    public synchronized boolean addAddress(String address,
                                           int prefixLength,
                                           String gateway,
                                           boolean ipv6,
                                           boolean net30) {
        if (builder == null) return false;
        try {
            builder.addAddress(address, prefixLength);
            return true;
        } catch (Exception error) {
            return false;
        }
    }

    public synchronized boolean addRoute(String address,
                                         int prefixLength,
                                         boolean ipv6,
                                         boolean exclude) {
        if (builder == null) return false;
        final String key = address + "/" + prefixLength + "/" + exclude;
        if (!routes.add(key)) return true;
        try {
            if (exclude) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    builder.excludeRoute(new IpPrefix(
                        InetAddress.getByName(address), prefixLength));
                }
            } else {
                builder.addRoute(address, prefixLength);
            }
            return true;
        } catch (Exception error) {
            routes.remove(key);
            return false;
        }
    }

    public synchronized boolean addDnsServer(String address) {
        if (builder == null || !dnsServers.add(address)) return builder != null;
        try {
            builder.addDnsServer(address);
            return true;
        } catch (Exception error) {
            dnsServers.remove(address);
            return false;
        }
    }

    public synchronized boolean addSearchDomain(String domain) {
        if (builder == null) return false;
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return true;
        if (!searchDomains.add(domain)) return true;
        try {
            builder.addSearchDomain(domain);
            return true;
        } catch (Exception error) {
            Log.w("OpenVPNAndroid", "addSearchDomain failed: " + domain, error);
            searchDomains.remove(domain);
            return true;
        }
    }

    public synchronized boolean setMtu(int mtu) {
        if (builder == null) return false;
        builder.setMtu(mtu);
        return true;
    }

    public synchronized boolean setAllowFamily(int family, boolean allow) {
        if (builder == null) return false;
        if (family == OsConstants.AF_INET) {
            ipv4Allowed = allow;
        } else if (family == OsConstants.AF_INET6) {
            ipv6Allowed = allow;
        }
        try {
            if (!ipv4Allowed && ipv6Allowed) {
                builder.allowFamily(OsConstants.AF_INET6);
            } else if (ipv4Allowed && !ipv6Allowed) {
                builder.allowFamily(OsConstants.AF_INET);
            }
            return true;
        } catch (Exception error) {
            return false;
        }
    }

    public synchronized int establish() {
        if (builder == null) return -1;
        try {
            final ParcelFileDescriptor descriptor = builder.establish();
            if (descriptor == null) return -1;
            final int fd = descriptor.detachFd();
            builder = null;
            return fd;
        } catch (Exception error) {
            builder = null;
            return -1;
        }
    }

    public synchronized void teardown(boolean disconnect) {
        builder = null;
    }

    public boolean protect(int fd) {
        return service.protect(fd);
    }
}
