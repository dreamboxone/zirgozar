# Finding out how the network filters: `zgz-dpi`

"It does not work" has four different causes, and each has a different cure.
`zgz-dpi` measures which one it is, from the router itself — which does not go
through the tunnel, so what it sees is what the uplink really does to an
ordinary connection.

```
zgz-dpi diagnose [domain ...]   measure; writes /var/run/zirgozar/dpi.json and prints it
zgz-dpi status                  print the last result
zgz-dpi apply                   turn on what the last result recommends
zgz-dpi auto                    the unattended form (see below)
zgz-dpi history                 the last 24 measurements, as a JSON array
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

## Unattended mode

`zgz-dpi auto` is what the router runs by itself when **Other Settings → Automatic
censorship check** (`dpi_auto`) is on. Cron starts it every `dpi_auto_hours`
hours (1, 2, 3, 4, 6, 8, 12 or 24; six by default), at minute 17.

* It makes the same measurement as `diagnose`.
* One sighting is not enough. The fragment is turned on only after
  `dpi_auto_confirm` measurements in a row (two by default, one to ten) have each
  found the TLS hello being cut by name. A healthy network, an unclear result or
  a failed measurement starts the count again, so a bad minute on the uplink
  does not change anything.
* It only ever switches the fragment **on**. When that changed something, and the
  main switch is on and the tunnel is running, the tunnel is restarted so the
  setting is read.
* It is off by default, because it restarts the tunnel when it acts.

## Resolvers

The independent answers come from DoH resolvers reached by address
(`1.1.1.1`, `8.8.8.8`, `9.9.9.9:5053`, `1.0.0.1`, `8.8.4.4`), tried in turn: when one of them is
itself blocked the next one answers. Both compact (Cloudflare) and pretty-printed
(`dns.google`) JSON are read. `ZGZ_DPI_DOH` replaces the list.

## History

Every measurement leaves one line (time and the five counts) in
`/var/run/zirgozar/dpi.history`; the newest 24 are kept. `zgz-dpi history`
prints them as a JSON array, and LuCI's JSON-RPC answers `action dpi_history`
the same. A filter that comes and goes (a bad evening, one uplink of two) looks
different there from one that is always present. The file is in RAM, so it costs
the flash nothing and is gone at reboot.
