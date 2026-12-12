import ipaddress
import socket
from urllib.parse import urlsplit

MIN_INTERVAL_S = 10
MAX_INTERVAL_S = 86_400  # 1 nap

# Belso / nem nyilvanos nevek: Docker-, Kubernetes- es helyi nevek.
_BLOCKED_SUFFIXES = (".local", ".localhost", ".internal", ".svc", ".cluster.local")


def next_status(ok: bool) -> str:
    return "up" if ok else "down"


def should_notify(prev: str, new: str) -> bool:
    return (new == "down" and prev != "down") or (prev == "down" and new == "up")


def _ip_reason(ip: ipaddress.IPv4Address | ipaddress.IPv6Address) -> str | None:
    # is_global hamis a privat, loopback, link-local (169.254.x.x, metadata), CGNAT es fenntartott tartomanyokra
    if not ip.is_global or ip.is_multicast:
        return f"nem nyilvanos cim: {ip}"
    return None


def url_block_reason(url: str) -> str | None:
    """Statikus ellenorzes (DNS nelkul): None, ha a cim elfogadhato, kulonben az elutasitas oka."""
    parts = urlsplit(url)
    host = (parts.hostname or "").lower().rstrip(".")
    if parts.scheme not in ("http", "https"):
        return "csak http es https engedett"
    if not host:
        return "hianyzik a hosztnev"
    try:
        return _ip_reason(ipaddress.ip_address(host))
    except ValueError:
        pass  # nem IP-literal, hosztnev
    if host == "localhost" or host.endswith(_BLOCKED_SUFFIXES):
        return "belso hosztnev"
    if "." not in host:
        return "egyetlen cimkebol allo (belso) hosztnev"
    return None


def resolved_block_reason(url: str) -> str | None:
    """Futasidejű ellenorzes a workerben: a feloldott cimek mindegyike nyilvanos legyen.

    Ez fogja meg azokat a neveket, amelyek belso cimre mutatnak (pl. rovidített IP-formak).
    Ismert korlat: a feloldas es a tenyleges kapcsolodas kozott a DNS valtozhat (DNS rebinding).
    """
    parts = urlsplit(url)
    host = (parts.hostname or "").lower().rstrip(".")
    if parts.scheme not in ("http", "https") or not host:
        return "ervenytelen URL"
    try:
        infos = socket.getaddrinfo(host, None)
    except socket.gaierror:
        return None  # a nem feloldhato nevet a kapcsolodas hibaja kezeli (down)
    for info in infos:
        reason = _ip_reason(ipaddress.ip_address(info[4][0]))
        if reason:
            return reason
    return None
