"""Create private upstream TLS identities for a fresh deployment."""

import os
import shutil
import subprocess
import sys
from pathlib import Path


def main() -> None:
    os.umask(0o077)
    root = Path(os.environ.get("UPSTREAM_PKI_DIR") or ".secrets/upstream")
    root.parent.mkdir(parents=True, exist_ok=True)
    try:
        root.mkdir()
    except FileExistsError:
        sys.exit(
            f"PKI directory already exists: {root}\nBack up and rotate existing identities explicitly."
        )
    for child in ("ca", "proxy", "sidecar"):
        (root / child).mkdir()

    def openssl(*args: str) -> None:
        subprocess.run(
            ["openssl", *args],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )

    def p(name: str) -> str:
        return str(root / name)

    openssl(
        "req",
        "-x509",
        "-newkey",
        "rsa:3072",
        "-nodes",
        "-days",
        "365",
        "-subj",
        "/CN=SimpleTickets upstream CA",
        "-keyout",
        p("ca/ca.key"),
        "-out",
        p("ca/ca.crt"),
    )

    def issue(directory: str, role: str, subject: str, extensions: str) -> None:
        openssl(
            "req",
            "-newkey",
            "rsa:3072",
            "-nodes",
            "-subj",
            f"/CN={subject}",
            "-keyout",
            p(f"{directory}/{role}.key"),
            "-out",
            p(f"ca/{role}.csr"),
        )
        (root / f"ca/{role}.ext").write_text(extensions + "\n")
        openssl(
            "x509",
            "-req",
            "-days",
            "90",
            "-in",
            p(f"ca/{role}.csr"),
            "-CA",
            p("ca/ca.crt"),
            "-CAkey",
            p("ca/ca.key"),
            "-CAcreateserial",
            "-extfile",
            p(f"ca/{role}.ext"),
            "-out",
            p(f"{directory}/{role}.crt"),
        )
        shutil.copyfile(root / "ca/ca.crt", root / directory / "ca.crt")

    issue(
        "sidecar",
        "server",
        "backend.internal",
        "subjectAltName=DNS:backend.internal\nextendedKeyUsage=serverAuth",
    )
    issue("proxy", "client", "simpletickets-proxy", "extendedKeyUsage=clientAuth")
    print(
        f"Upstream identities created in {root}. Protect the CA key and rotate before 90 days."
    )


if __name__ == "__main__":
    main()
