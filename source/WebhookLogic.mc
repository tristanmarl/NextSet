import Toybox.Communications;
import Toybox.Lang;

// The sync webhook: which address may be called, what is sent and what a reply means. The address
// can hold a secret: never log it, and show nothing but host().
module WebhookLogic {
    const DONE = 0;
    const RETRY = 1;
    const FINAL = 2;

    const MAX_URL_BYTES = 512;
    // A call that could not be delivered is given up after this long.
    const MAX_AGE_SEC = 604800;

    // https://, a host, at most 512 bytes of printable ASCII without spaces.
    function validUrl(url as String?) as Boolean {
        return host(url) != null;
    }

    // The host alone (no user info, port, path or query); null when the address is not valid.
    function host(url as String?) as String? {
        if (url == null) {
            return null;
        }
        var text = url as String;
        if (text.length() <= 8 || text.length() > MAX_URL_BYTES ||
            !Model.sameString(text.substring(0, 8), "https://")) {
            return null;
        }
        var bytes = text.toUtf8Array();
        var end = -1;
        for (var i = 0; i < bytes.size(); i++) {
            if (bytes[i] <= 32 || bytes[i] >= 127) {
                return null;
            }
            // "/", "?" or "#" ends the authority.
            if (end < 0 && i >= 8 && (bytes[i] == 47 || bytes[i] == 63 || bytes[i] == 35)) {
                end = i;
            }
        }
        if (end < 0) {
            end = bytes.size();
        }
        var from = 8;
        for (var i = 8; i < end; i++) {
            // "@": what precedes it is user info.
            if (bytes[i] == 64) {
                from = i + 1;
            }
        }
        var to = from;
        if (to < end && bytes[to] == 91) {
            // "[" IPv6 "]"
            while (to < end && bytes[to] != 93) {
                to++;
            }
            if (to == end || to == from + 1) {
                return null;
            }
            to++;
        } else {
            // ":" starts the port.
            while (to < end && bytes[to] != 58) {
                to++;
            }
        }
        return to > from ? text.substring(from, to) as String : null;
    }

    // Nothing but the content type: never the Liftosaur key, a device id or the client name.
    function headers() as Dictionary {
        return {"Content-Type" => Communications.REQUEST_CONTENT_TYPE_JSON};
    }

    // Done also covers replies the watch could not use although the server answered (not JSON,
    // wrong content type, too large). -104 (no phone) is tried again.
    function outcome(code as Number) as Number {
        if ((code >= 200 && code < 300) || code == -400 || code == -1002 || code == -402 ||
            code == -403) {
            return DONE;
        }
        return LiftosaurLogic.retryable(code) || code == -104 ? RETRY : FINAL;
    }

    // Settings → Test webhook.
    function testText(code as Number) as String {
        var result = outcome(code);
        if (result == DONE) {
            return "Webhook OK";
        }
        if (code == -104) {
            return "Phone not connected";
        }
        return (result == RETRY ? "No response · " : "Webhook failed · ") +
            LiftosaurLogic.codeLabel(code);
    }
}
