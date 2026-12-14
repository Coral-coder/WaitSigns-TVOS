"""The server's own certificate. Made once on first start; the app checks it against the fingerprint in its key."""
import datetime
import hashlib
import ipaddress
import socket

from .config import data_dir


def paths():
    d = data_dir() / "tls"
    d.mkdir(exist_ok=True)
    return d / "cert.pem", d / "key.pem"


def ensure():
    cert_p, key_p = paths()
    if cert_p.exists() and key_p.exists():
        return cert_p, key_p
    from cryptography import x509
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import ec
    from cryptography.x509.oid import NameOID

    key = ec.generate_private_key(ec.SECP256R1())
    name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "ParkWait server")])
    now = datetime.datetime.now(datetime.timezone.utc)
    alt = [x509.DNSName(socket.gethostname() or "parkwait"), x509.IPAddress(ipaddress.ip_address("127.0.0.1"))]
    cert = (x509.CertificateBuilder().subject_name(name).issuer_name(name).public_key(key.public_key())
            .serial_number(x509.random_serial_number())
            .not_valid_before(now - datetime.timedelta(days=1))
            .not_valid_after(now + datetime.timedelta(days=3650))
            .add_extension(x509.SubjectAlternativeName(alt), critical=False)
            .add_extension(x509.BasicConstraints(ca=False, path_length=None), critical=True)
            .sign(key, hashes.SHA256()))
    key_p.write_bytes(key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                        serialization.NoEncryption()))
    cert_p.write_bytes(cert.public_bytes(serialization.Encoding.PEM))
    return cert_p, key_p


def fingerprint():
    """SHA-256 of the certificate (DER), lowercase hex."""
    import ssl
    cert_p, _ = ensure()
    der = ssl.PEM_cert_to_DER_cert(cert_p.read_text(encoding="ascii"))
    return hashlib.sha256(der).hexdigest()
