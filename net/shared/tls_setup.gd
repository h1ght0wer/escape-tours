class_name TlsSetup
extends RefCounted
## Builds the TLSOptions both ends of the relay connection need (OI-08).
##
## The engine API this rests on - TLSOptions.server(key, certificate), TLSOptions.client,
## TLSOptions.client_unsafe, X509Certificate.load, CryptoKey.load - was checked against this
## engine build's own class reference before it was used (ADR-0013).
##
## Every builder answers {"ok", "options", "reason"} instead of asserting or silently falling
## back: a relay that cannot load its certificate has to say why and stop, and a client told
## to trust a file that is not there must not quietly continue without trust.

## Server side. Both paths empty is the plain ws:// default and is not an error - TLS is
## opt-in. One without the other is a configuration mistake and is refused.
static func server_options(cert_path: String, key_path: String) -> Dictionary:
	if cert_path.is_empty() and key_path.is_empty():
		return {"ok": true, "options": null, "reason": ""}
	if cert_path.is_empty() or key_path.is_empty():
		return {
			"ok": false,
			"options": null,
			"reason": "TLS needs both a certificate (--tls-cert / ESCAPE_TOURS_TLS_CERT) and a key (--tls-key / ESCAPE_TOURS_TLS_KEY); got only one",
		}
	var certificate := X509Certificate.new()
	var cert_error := certificate.load(cert_path)
	if cert_error != OK:
		return {
			"ok": false,
			"options": null,
			"reason": "could not load the TLS certificate %s (%s)" % [cert_path, error_string(cert_error)],
		}
	var key := CryptoKey.new()
	var key_error := key.load(key_path, false)
	if key_error != OK:
		return {
			"ok": false,
			"options": null,
			"reason": "could not load the TLS key %s (%s)" % [key_path, error_string(key_error)],
		}
	return {"ok": true, "options": TLSOptions.server(key, certificate), "reason": ""}


## Client side. `insecure` is the LAN escape hatch: it stops checking the server's
## certificate against anything (the common name is never verified), and a trusted file
## given alongside it still pins what may be presented. Without `insecure` the system
## trust store is used when no trusted file was given - which is what a wss:// address
## behind a real certificate needs, and why a self-signed one is refused until the
## operator trusts the file or says --tls-insecure.
static func client_options(trust_path: String, insecure: bool) -> Dictionary:
	var trusted: X509Certificate = null
	if not trust_path.is_empty():
		trusted = X509Certificate.new()
		var cert_error := trusted.load(trust_path)
		if cert_error != OK:
			return {
				"ok": false,
				"options": null,
				"reason": "could not load the trusted certificate file %s (%s)" % [trust_path, error_string(cert_error)],
			}
	if insecure:
		return {"ok": true, "options": TLSOptions.client_unsafe(trusted), "reason": ""}
	return {"ok": true, "options": TLSOptions.client(trusted), "reason": ""}