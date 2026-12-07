# Finding out how the network filters: `zgz-dpi`

"It does not work" has four different causes, and each has a different cure.
`zgz-dpi` measures which one it is, from the router itself — which does not go
through the tunnel, so what it sees is what the uplink really does to an
ordinary connection.

```
zgz-dpi diagnose [domain ...]   measure; writes /var/run/zirgozar/dpi.json and prints it
zgz-dpi status                  print the last result
zgz-dpi apply                   turn on what the last result recommends
```

| Verdict | What was measured | Cure |
|---|---|---|
| `dns_poisoned` | the resolver answered with a private, shared, loopback or reserved address (a block page is served from `10.10.34.x`), or with nothing while an independent resolver had an answer | encrypted DNS |
| `sni_filtered` | the TCP connection is fine, the TLS hello is cut when it names the site, and the same address answers a hello that names nothing | **TCP fragment** (`option fragment`) |
| `ip_blocked` | no TCP connection to the address, named or not | send that traffic through the tunnel |
| `unclear` | something failed, but not in a way that tells these apart | nothing is recommended |

## Why it can be trusted not to cry wolf

* A recommendation is made only on a **contrast** — the real name fails while
  the nameless control works — never on a failure alone. A server that refuses
  a hello with no name, a dead address, or a CDN that gives different clients
  different addresses is `unclear`, not a censor.
* The independent answer comes from a DoH resolver reached **by address**
  (`https://1.1.1.1/dns-query`, then `https://8.8.8.8/resolve`): there is no
  name to poison and no plain-text query to rewrite.
* The site is tested at the address that resolver gave, so a poisoned answer is
  never dialled and never stands in for a blocked site.
* Nothing is changed without `apply`, `apply` only ever switches something
  **on**, and it never restarts the tunnel.

## Settings

`option dpi_domains 'a.example b.example'` — the sites measured (space
separated, at most twelve). Empty is the built-in list of seven. They are
measured in parallel, so a run takes about as long as the slowest site.

From LuCI's JSON-RPC: `action dpi_diagnose` starts the measurement as a job
(read the result from `/var/run/zirgozar/dpi.json`), and `action dpi_apply`
turns on the recommendation and answers `{"ok":true,"changed":["fragment"]}`.

Tested by `test/test-dpi.sh` with stand-ins for `curl`, `nslookup` and `uci`.
