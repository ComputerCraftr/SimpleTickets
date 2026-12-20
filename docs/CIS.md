# NGINX benchmark assessment

The deployment owner should verify each control in CIS NGINX Benchmark v3.1.0 on the deployed host. This assessment covers the development proxy and the production edge proxy. The internal TLS sidecar accepts client certificates on the private network. Each release needs a record of the image digest, effective settings, test date, evidence and exceptions. Local checks do not certify a live deployment.

**Evidence key.** Configured means the setting is present in [development](../config/nginx/nginx.conf) or the [production template](../config/nginx/nginx.prod.conf.template). Tested means a disposable container passed the check in [the traffic tests](../scripts/check-nginx-traffic.py). Image refers to inspection of the local NGINX 1.31.11 Alpine image. Host means the result depends on the deployed system. Development uses loopback HTTP, so production TLS controls do not apply there.

| Control | Profiles | Recommendation | Evidence and next check | Development | Production |
| --- | --- | --- | --- |
| 1.1.1 | Level 1 - Webserver / Level 1 - Proxy | Ensure NGINX is installed | Local image runs nginx/1.31.11. Verify the deployed digest and version. | Image | Image |
| 1.2.1 | Level 1 - Webserver / Level 1 - Proxy | Ensure package manager repositories are properly configured | Local image uses Alpine v3.24 main and community over HTTPS. Inspect build provenance. | Image | Image |
| 1.2.2 | Level 1 - Webserver / Level 1 - Proxy | Ensure the latest software package is installed | Unpinned nginx:alpine; verify update policy and image digest | Host | Host |
| 2.1.1 | Level 1 - Webserver / Level 1 - Proxy | Ensure only required dynamic modules are loaded | No dynamic load_module directives in supplied configurations. Review nginx -T after mounting files. | Configured | Configured |
| 2.2.1 | Level 1 - Webserver / Level 1 - Proxy | Ensure that NGINX is run using a non-privileged, dedicated service account | Compose runs master and workers as UID 101 without capabilities. Disposable tests passed; inspect deployed processes | Image | Image |
| 2.2.2 | Level 1 - Webserver / Level 1 - Proxy | Ensure the NGINX service account is locked | Local nginx:alpine shadow entry is locked with !. Verify deployed image | Image | Image |
| 2.2.3 | Level 1 - Webserver / Level 1 - Proxy | Ensure the NGINX service account has an invalid shell | Local nginx:alpine uses /sbin/nologin. Verify deployed image | Image | Image |
| 2.3.1 | Level 1 - Webserver / Level 1 - Proxy | Ensure NGINX directories and files are owned by root | Local image /etc/nginx and default config owned root:root. Inspect mounted config owners | Image | Image |
| 2.3.2 | Level 1 - Webserver / Level 1 - Proxy | Ensure access to NGINX directories and files is restricted | Local image /etc/nginx mode 755 and config mode 644. Inspect mounted files | Image | Image |
| 2.3.3 | Level 1 - Webserver / Level 1 - Proxy | Ensure the NGINX process ID (PID) file is secured | PID uses a UID 101 private tmpfs at /tmp/nginx.pid. Verify deployed namespace | Image | Image |
| 2.4.1 | Level 1 - Webserver / Level 1 - Proxy | Ensure NGINX only listens for network connections on authorized ports | Dev loopback HTTP. Production TCP 80 and 443 plus UDP 443. Verify firewall rules and private port 3443. | Configured | Configured |
| 2.4.2 | Level 1 - Webserver / Level 1 - Proxy | Ensure requests for unknown host names are rejected | Production rejects unknown hostnames; dev allows localhost and 127.0.0.1 | Configured | Configured |
| 2.4.3 | Level 1 - Webserver / Level 1 - Proxy | Ensure keepalive_timeout is 10 seconds or less, but not 0 | keepalive_timeout 10s; test effective configuration | Configured | Configured |
| 2.4.4 | Level 1 - Webserver / Level 1 - Proxy | Ensure send_timeout is set to 10 seconds or less, but not 0 | send_timeout 10s; test effective configuration | Configured | Configured |
| 2.5.1 | Level 1 - Webserver / Level 1 - Proxy | Ensure server_tokens directive is set to `off` | server_tokens off; test response | Configured | Configured |
| 2.5.2 | Level 1 - Webserver / Level 1 - Proxy | Ensure default error and index.html pages do not reference NGINX | Neutral text for common NGINX error statuses; verify all exposed response paths | Tested | Configured |
| 2.5.3 | Level 1 - Webserver / Level 1 - Proxy | Ensure hidden file serving is disabled | Hidden path deny rule; test requests | Tested | Configured |
| 2.5.4 | Level 1 - Proxy | Ensure the NGINX reverse proxy does not enable information disclosure | X-Powered-By hidden; inspect other upstream response headers | Configured | Configured |
| 3.1 | Level 1 - Webserver / Level 1 - Proxy | Ensure detailed logging is enabled | Inspect container log collection and retention | Host | Host |
| 3.2 | Level 1 - Webserver / Level 1 - Proxy | Ensure access logging is enabled | access_log stdout; inspect deployed log driver | Configured | Configured |
| 3.3 | Level 1 - Webserver / Level 1 - Proxy | Ensure error logging is enabled and set to the info logging level | error_log stderr info; inspect deployed log driver | Configured | Configured |
| 3.4 | Level 1 - Proxy | Ensure proxies pass source IP information | X-Real-IP and X-Forwarded-For set at proxy; test forwarded client address | Tested | Configured |
| 4.1.1 | Level 1 - Webserver / Level 1 - Proxy | Ensure HTTP is redirected to HTTPS | Production redirects HTTP except ACME challenge; dev uses HTTP | N/A | Configured |
| 4.1.2 | Level 1 - Webserver / Level 1 - Proxy | Ensure a trusted certificate and trust chain is installed | Production mounts certificate chain; verify trusted live certificate | N/A | Host |
| 4.1.3 | Level 1 - Webserver / Level 1 - Proxy | Ensure private key permissions are restricted | Inspect production certificate volume and host permissions | N/A | Host |
| 4.1.4 | Level 1 - Webserver / Level 1 - Proxy | Ensure only modern TLS protocols are used | Production allows TLS 1.2 and 1.3; disposable TLS routing test passed; probe live endpoint | N/A | Configured |
| 4.1.5 | Level 1 - Webserver / Level 1 - Proxy | Disable weak ciphers | Production restricts TLS 1.2 ciphers; probe live endpoint | N/A | Configured |
| 4.1.6 | Level 1 - Webserver / Level 1 - Proxy | Ensure awareness of TLS 1.3 new Diffie-Hellman parameters | Review negotiated TLS 1.3 groups on live endpoint | N/A | Host |
| 4.1.7 | Level 1 - Webserver / Level 1 - Proxy | Ensure Online Certificate Status Protocol (OCSP) stapling is enabled | Production enables OCSP stapling; check live certificate and response | N/A | Host |
| 4.1.8 | Level 1 - Webserver / Level 1 - Proxy | Ensure HTTP Strict Transport Security (HSTS) is enabled | Production HSTS enabled; probe each response path | N/A | Tested |
| 4.1.9 | Level 1 - Proxy | Ensure upstream server traffic is authenticated with a client certificate | Proxy presents a client certificate and sidecar requires it; disposable test confirms missing identity is rejected. Verify deployed certificates and permissions | N/A | Tested |
| 4.1.10 | Level 2 - Proxy | Ensure the upstream traffic server certificate is trusted | Proxy verifies backend.internal against a private CA; disposable test confirms an untrusted CA fails. Verify deployed certificate rotation | N/A | Tested |
| 4.1.11 | Level 1 - Webserver / Level 1 - Proxy | Ensure Secure Session Resumption is Enabled | Production disables session tickets and sets session cache; verify live endpoint | N/A | Configured |
| 4.1.12 | Level 2 - Webserver | Ensure HTTP/3.0 is used | Production enables QUIC and advertises h3 on port 443. Local HTTP/3 request passed inside Docker. Verify the external UDP route | N/A | Configured |
| 5.1.1 | Level 2 - Webserver / Level 2 - Proxy | Ensure allow and deny filters limit access to specific IP addresses | The development port binds to loopback. Production requires ADMIN_NETWORK for the admin UI and API. Verify the trusted network as seen at the edge, especially behind NAT. | Configured | Configured |
| 5.1.2 | Level 1 - Webserver / Level 1 - Proxy | Ensure only approved HTTP methods are allowed | Configured method allowlist; exercise denied methods | Tested | Configured |
| 5.2.1 | Level 1 - Webserver / Level 1 - Proxy | Ensure timeout values for reading the client header and body are set correctly | Header and body timeouts 10s; verify effective settings | Configured | Configured |
| 5.2.2 | Level 1 - Webserver / Level 1 - Proxy | Ensure the maximum request body size is set correctly | 10 MB request body limit; test rejection | Configured | Configured |
| 5.2.3 | Level 1 - Webserver / Level 1 - Proxy | Ensure the maximum buffer size for URIs is defined | large_client_header_buffers 2 1k; test oversized URI | Configured | Configured |
| 5.2.4 | Level 2 - Webserver / Level 2 - Proxy | Ensure the number of connections per IP address is limited | 20 connections per IP; test concurrent requests | Configured | Configured |
| 5.2.5 | Level 2 - Webserver / Level 2 - Proxy | Ensure rate limits by IP address are set | General API and auth rate zones; test controlled traffic | Tested | Configured |
| 5.3.1 | Level 1 - Webserver | Ensure X-Content-Type-Options header is configured and enabled | nosniff configured; test all response paths | Configured | Configured |
| 5.3.2 | Level 2 - Webserver | Ensure that Content Security Policy (CSP) is enabled and configured properly | CSP configured; test all response paths | Configured | Configured |
| 5.3.3 | Level 2 - Webserver | Ensure the Referrer Policy is enabled and configured properly | Referrer-Policy configured; test all response paths | Configured | Configured |

## Checks performed

The [Compose integration test](../scripts/check_compose.py) verifies that UID 101 can read the frontend but cannot modify it. Production ships root-owned files with group 101 and mode 0440 in the NGINX image. Development instead mounts the publisher’s volume read-only. The test checks inherited headers on the shell and assets, restricted administration routes and the absence of SPA fallback on missing assets and API paths.

Both Compose files pass `docker compose config --quiet` with temporary production values. `scripts/check-nginx.sh` passes syntax checks for both configurations with a disposable self-signed certificate. The certificate does not contain an OCSP responder, so the test emits a stapling warning. `python3 scripts/check-nginx-traffic.py` passes development proxy checks for routes, cookie and CSRF header forwarding, forwarded IP replacement, hidden path denial and auth rate limiting against a stub upstream. These checks do not verify the deployed host, application CSRF behavior or live TLS.

Local runtime tests exercise production TLS routing and HSTS using an untrusted, disposable certificate. They do not establish live certificate trust or OCSP status. Certificate bootstrap uses standalone HTTP-01 and requires the public port 80 to be available.

## Upstream TLS operation

Before starting production, run `scripts/init-upstream-pki.sh` once. It creates a private CA and 90-day proxy and server certificates in `.secrets/upstream`, excluded from Git and Docker builds. The CA private key is not mounted into any service. A privileged Certbot helper stages only needed identities into separate private volumes owned by UID 101. Limit access to the host directory and back it up securely.

For rotation, generate a new directory with `UPSTREAM_PKI_DIR=.secrets/upstream-next scripts/init-upstream-pki.sh`, then set `UPSTREAM_PKI_DIR=.secrets/upstream-next` for Compose and recreate Certbot to stage the new keys, wait for its health check, then recreate both the sidecar and public proxy together. Verify traffic and retain the prior CA securely until rollback is no longer needed. Monitor the 90-day leaf expiry and rotate in advance. Never generate a replacement over an existing directory.

The production application listens on loopback. The sidecar shares its network namespace and only accepts clients presenting a certificate signed by this private CA. The public proxy verifies the sidecar hostname and certificate. Development retains its HTTP upstream.

Production advertises HTTP/3 on external UDP port 443. Deployments changing the external HTTPS port must also update the Alt-Svc header and firewall. The automated test checks the advertisement. A separate HTTP/3 request with aioquic 1.3.0 passed inside the disposable proxy network namespace. Docker Desktop refused the forwarded UDP connection from the host. Verify the public UDP route before relying on HTTP/3.

The Certbot service stages live certificates and the separate client and server identities into restricted named volumes before NGINX starts. It updates the staged copies after renewal. Production proxy and sidecar read only their own staged identities. NGINX listens on internal ports 8080 and 8443, which Compose maps to the external HTTP and HTTPS ports. Actual live certificate issuance and renewal require deployment verification.
