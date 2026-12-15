"""Opens the server's port on the home router with UPnP and keeps the mapping alive.

Every step that fails says which step it was, so the status page can show why the port isn't open.
"""
import re
import select
import socket
import time
import urllib.parse
import xml.etree.ElementTree as ET

from .util import SESSION

SSDP = ("239.255.255.250", 1900)
TARGETS = ("urn:schemas-upnp-org:device:InternetGatewayDevice:2",
           "urn:schemas-upnp-org:device:InternetGatewayDevice:1",
           "urn:schemas-upnp-org:service:WANIPConnection:1",
           "urn:schemas-upnp-org:service:WANPPPConnection:1",
           "upnp:rootdevice")
SERVICES = ("urn:schemas-upnp-org:service:WANIPConnection:2",
            "urn:schemas-upnp-org:service:WANIPConnection:1",
            "urn:schemas-upnp-org:service:WANPPPConnection:1")
LEASE = 3600
RENEW = 20 * 60
RETRY_FIRST = 15
RETRY_MAX = 120
DESCRIPTION = "ParkWait server"


class UPnPError(Exception):
    pass


def local_ipv4s():
    """This PC's IPv4 addresses on its networks (home network first), so the search goes out on each one.
    A PC with a VPN or virtual adapters can otherwise send it where no router hears it."""
    out = []
    first = local_ip()
    if first:
        out.append(first)
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ip = info[4][0]
            if ip not in out and not ip.startswith(("127.", "169.254.")):
                out.append(ip)
    except OSError:
        pass
    return out


def home_addresses(preferred=None, limit=4):
    """The addresses a phone on the home network can try, best first: the one facing the router, then this PC's
    other private addresses, then VPN-style 100.64/10 ones. A PC with a VPN or virtual adapters has several, and the
    default route can point at the wrong one, so devices are given each of them."""
    import ipaddress
    seen, rank = [], {}
    for ip in ([preferred] if preferred else []) + local_ipv4s():
        if not ip or ip in seen:
            continue
        try:
            a = ipaddress.ip_address(ip)
        except ValueError:
            continue
        if a.version != 4 or a.is_loopback or a.is_link_local or a.is_unspecified:
            continue
        seen.append(ip)
        if ip == preferred:
            rank[ip] = 0
        elif a in ipaddress.ip_network("100.64.0.0/10"):
            rank[ip] = 2
        elif a.is_private:
            rank[ip] = 1
        else:
            rank[ip] = 3
    return sorted(seen, key=lambda ip: rank[ip])[:limit]


def discover(timeout=4.0):
    """Returns the description URLs of the devices that answered the UPnP search, asked on every network."""
    socks = []
    for ip in local_ipv4s() or [None]:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
        try:
            s.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 2)
            if ip:
                s.bind((ip, 0))
                s.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_IF, socket.inet_aton(ip))
            for st in TARGETS:
                msg = ("M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\n"
                       f"MX: 2\r\nST: {st}\r\n\r\n")
                s.sendto(msg.encode(), SSDP)
            socks.append(s)
        except OSError:
            s.close()
    found = []
    try:
        end = time.time() + timeout
        while socks and time.time() < end:
            ready, _, _ = select.select(socks, [], [], max(0.0, end - time.time()))
            if not ready:
                break
            for s in ready:
                try:
                    data, _ = s.recvfrom(4096)
                except OSError:
                    continue
                m = re.search(rb"(?im)^location:\s*(\S+)", data)
                if m:
                    loc = m.group(1).decode(errors="replace")
                    if loc not in found:
                        found.append(loc)
        return found
    finally:
        for s in socks:
            s.close()


def control_url(location, xml_text):
    """Finds the WAN connection service in a router's description. Returns (control URL, service type) or None."""
    root = ET.fromstring(xml_text)
    ns = {"d": "urn:schemas-upnp-org:device-1-0"}
    base = root.findtext("d:URLBase", default="", namespaces=ns) or location
    for want in SERVICES:
        for svc in root.iter("{urn:schemas-upnp-org:device-1-0}service"):
            st = svc.findtext("d:serviceType", default="", namespaces=ns)
            if st == want:
                ctl = svc.findtext("d:controlURL", default="", namespaces=ns)
                return urllib.parse.urljoin(base, ctl), st
    return None


def _soap(url, service, action, args):
    body = "".join(f"<{k}>{v}</{k}>" for k, v in args)
    env = ('<?xml version="1.0"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
           's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>'
           f'<u:{action} xmlns:u="{service}">{body}</u:{action}></s:Body></s:Envelope>')
    r = SESSION.post(url, data=env.encode(), timeout=10, headers={
        "Content-Type": 'text/xml; charset="utf-8"', "SOAPAction": f'"{service}#{action}"'})
    if r.status_code != 200:
        code = re.search(r"<errorCode>(\d+)</errorCode>", r.text)
        desc = re.search(r"<errorDescription>([^<]*)</errorDescription>", r.text)
        raise UPnPError(f"router refused {action}: HTTP {r.status_code}"
                        + (f", error {code.group(1)}" if code else "")
                        + (f" ({desc.group(1)})" if desc else ""))
    return r.text


def lan_ip(router_url):
    host = urllib.parse.urlparse(router_url).hostname
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect((host, 1900))
        return s.getsockname()[0]
    finally:
        s.close()


def local_ip():
    """This PC's address on the home network (no packet is sent)."""
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(("192.0.2.1", 9))
            return s.getsockname()[0]
    except OSError:
        return None


class PortMapper:
    def __init__(self, port):
        self.port = port
        self.ctl = None
        self.service = None
        self.permanent = False
        self.fails = 0
        self.state = {"ok": False, "port": port, "message": "not tried yet"}

    def _find(self):
        locs = discover()
        if not locs:
            raise UPnPError("no router answered the UPnP search; UPnP may be off on the router")
        errors = []
        for loc in locs:
            try:
                r = SESSION.get(loc, timeout=5)
                r.raise_for_status()
                hit = control_url(loc, r.text)
                if hit:
                    self.ctl, self.service = hit
                    return
                errors.append(f"{loc}: no WAN connection service")
            except Exception as e:  # noqa: BLE001
                errors.append(f"{loc}: {e}")
        raise UPnPError("router found but it offers no port mapping service (" + "; ".join(errors)[:300] + ")")

    def _map(self, internal):
        lease = 0 if self.permanent else LEASE
        try:
            _soap(self.ctl, self.service, "AddPortMapping", [
                ("NewRemoteHost", ""), ("NewExternalPort", self.port), ("NewProtocol", "TCP"),
                ("NewInternalPort", self.port), ("NewInternalClient", internal), ("NewEnabled", 1),
                ("NewPortMappingDescription", DESCRIPTION), ("NewLeaseDuration", lease)])
        except UPnPError as e:
            if "725" in str(e) and not self.permanent:  # OnlyPermanentLeasesSupported
                self.permanent = True
                return self._map(internal)
            raise

    def refresh(self):
        """Adds or renews the mapping. Safe to call every few minutes."""
        try:
            if not self.ctl:
                self._find()
            internal = lan_ip(self.ctl)
            self._map(internal)
            ext = None
            try:
                txt = _soap(self.ctl, self.service, "GetExternalIPAddress", [])
                m = re.search(r"<NewExternalIPAddress>([^<]*)</NewExternalIPAddress>", txt)
                ext = m.group(1) if m and m.group(1) else None
            except UPnPError:
                pass
            self.fails = 0
            self.state = {"ok": True, "port": self.port, "internal": internal, "external_ip": ext,
                          "message": f"port {self.port} open on the router to {internal}", "ts": int(time.time())}
        except Exception as e:  # noqa: BLE001 - shown on the status page as is
            self.ctl = None
            self.fails += 1
            self.state = {"ok": False, "port": self.port, "internal": local_ip(), "message": f"UPnP: {e}",
                          "ts": int(time.time()), "fails": self.fails}
        return self.state

    def wait_after(self):
        """Seconds until the next try: 15 s after the first failure, doubling to every 2 minutes;
        20 minutes between renewals once the port is open."""
        if self.state.get("ok"):
            return RENEW
        return min(RETRY_MAX, RETRY_FIRST * 2 ** max(0, self.fails - 1))

    def run(self, stop, write=None):
        """Keeps trying on its own thread, so nothing else the server does can hold it up."""
        while not stop.is_set():
            st = dict(self.refresh())
            st["next"] = int(time.time() + self.wait_after())
            self.state = st
            if write:
                write(st)
            stop.wait(self.wait_after())

    def remove(self):
        if not self.ctl:
            return
        try:
            _soap(self.ctl, self.service, "DeletePortMapping",
                  [("NewRemoteHost", ""), ("NewExternalPort", self.port), ("NewProtocol", "TCP")])
        except Exception:  # noqa: BLE001
            pass
