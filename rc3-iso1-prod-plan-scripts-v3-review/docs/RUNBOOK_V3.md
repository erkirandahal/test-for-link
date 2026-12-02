# RC3 ISO1 production plan v3 - operator runbook

**Status: NOTHING IN THIS RUNBOOK IS AUTHORIZED. Production deployment remains unauthorized.** Each gate below is a separate, explicit, per-action authorization from the owner. A gate that is not
granted in writing stops the sequence. Commands are listed in the only order in which they may be run. Nothing here was run against the real host; every test used synthetic sandbox trees.

Symbols: `[LOCAL]` runs on the owner's machine only. `[READ]` reads production, changes nothing. `[CLOSES SITE]` renames the application folder away for the duration (the site returns 404 and cron/CLI entry points fail until it is reopened). `[WRITES]` writes only where stated.

## Gates

| Gate | What must be true / granted before the next block |
|---|---|
| G0 | Owner has read `LIMITATIONS_V3.md` and accepts it. |
| G1 | `[LOCAL]` The bundle verifies (L1-L3 below), and `PLAN_ROOT_SHA` was obtained out-of-band (not from the same place as the files). |
| G2 | Owner confirms the approved identity in `approved.env` against cPanel: account, the exact application path, the backup root (same filesystem as the application folder), and the absolute path of the root-owned PHP CLI to be used. `approved.env` pins `kirandah` and `/home/kirandah/trade.kiran-dahal.com.np/nepse` from project notes: they are **unconfirmed assumptions** until this gate. |
| G3 | **Verified web request lifetime recorded.** `approved.env` ships `APPROVED_WEB_LIFETIME_SECONDS=UNVERIFIED`, so backup, deploy and rollback REFUSE to close the site. The owner determines the longest time a web request to this application can run and records it (see "How to verify the web request lifetime"). Editing `approved.env` changes `SHA256SUMS` and therefore `PLAN_ROOT_SHA`: the new root hash must be re-published out-of-band and the changed bundle re-reviewed before G1 is repeated. |
| G4 | Authorization for **read-only** production commands (block R). |
| G5 | Authorization for the **backup** (block B): the site will be closed for about `DRAIN_SECONDS` plus the archive time (budget `MAX_CLOSED_SECONDS`). Cron runs in that window fail; cron e-mail may be sent if the job output is not redirected. Allowed only outside Mon-Fri 10:50-15:40 NPT (enforced; there is no override). |
| G6 | Authorization to upload the release archive into the (published, sealed) backup folder, then to run `stage.sh` (writes only inside that folder). |
| G7 | **All production callers accounted for.** `cron_classify.sh` covers only this account's `crontab -l`. Before any token migration is approved the owner completes the caller checklist below. |
| G8 | Authorization for the **deploy** (block D): closes the site, swaps ten files, reopens. Same time window rule as G5. |
| G9 | Authorization for **recovery** actions (blocks X and Y), only if a run was interrupted or failed. Rollback and reopen are not time-gated (they are recovery). |

## How to verify the web request lifetime (gate G3)

The scripts cannot observe in-flight web requests (see limitations). They rely on a number the owner verifies and pins. The number `L` must be at least the **maximum** of every limit that can keep one web request alive:

1. PHP `max_execution_time` for the web handler of this domain (cPanel MultiPHP INI Editor, and any `.user.ini` / `php.ini` in the application folder or its parents). The CLI value shown by `php_facts.sh` is **not** the web value.
2. PHP-FPM/LSAPI/suPHP limits: `request_terminate_timeout` (FPM), LSAPI/LiteSpeed script timeout, CGI/suPHP timeout.
3. Web server timeouts (Apache `Timeout`/`ProxyTimeout`, LiteSpeed connection and script timeouts) and any reverse proxy or CDN upstream timeout in front of the site.
4. The application's own outbound calls: they run inside the request, so they are bounded by (1) unless application code lifts the limit. `preflight.sh` and the close scripts refuse if application code calls `set_time_limit(0)` or `ignore_user_abort(true)` (static text check; comments can trigger it).
5. Keep-alive/streaming: if any endpoint streams or long-polls, its maximum duration counts.

Record `APPROVED_WEB_LIFETIME_SECONDS=<L>` (1-900) and `APPROVED_WEB_MARGIN_SECONDS=<M>` (1-600, shipped as 60). The scripts then require `DRAIN_SECONDS >= L + M` and `>= MIN_DRAIN_SECONDS` (30). If `L` cannot be established with confidence, **do not proceed**; there is no override and no in-script substitute for this fact.

## Block L - local verification [LOCAL]

```
cd scripts
L1  sha256sum -c SHA256SUMS                     # every line must say OK
L2  test "$(sha256sum SHA256SUMS | cut -d' ' -f1)" = "<PLAN_ROOT_SHA obtained out-of-band>" && echo ROOT_OK
    export PLAN_ROOT_SHA=<same value>
L3  DL=<folder holding the two release archives> bash local_prep.sh && . ./prep.env      # PREP_OK; archives authenticated by SHA-256 BEFORE extraction
    export PROD=<account>@<host>   PLANDIR=$PWD
    . ./rsh_def.sh && plan_load                  # PLAN_LOADED: 18 files verified against SHA256SUMS
    APP=$PLAN_APPROVED_APP ; BKROOT=$PLAN_APPROVED_BKROOT
    PHP=<absolute path of the root-owned PHP CLI confirmed at G2> ; PHP_EXPECT=8.2
```
`plan_load` refuses any folder that is not EXACTLY the 18 expected regular files. Keep review documents outside `scripts/`.

Every `rsh` call below sends one in-memory, hash-verified payload. Its byte count and SHA-256 travel in the ssh command line; the remote side writes the stdin bytes to a private temp file, checks both, and only then runs it. Any mismatch prints `NOTHING EXECUTED` and exits (92 length, 93 digest, 90/91/94/95 other).

## Block R - read-only (needs G4) [READ]

```
R1  rsh preflight.sh APP BASE_ALL                  # PREFLIGHT_OK ; also prints WEB_DRAIN_MODEL (UNVERIFIED until G3)
R2  rsh php_facts.sh APP PHP                       # CLI ini facts only; the web handler may differ (compare with cPanel)
R3  CFGPHP=${PLAN_TXT[cfg_facts.php]}; rsh inspect_config.sh APP PHP PHP_EXPECT CFGPHP
                                                   # REQUIRED: INSPECT_COMPLETE. INSPECT_FAILED (lint/inspection error) or INSPECT_AMBIGUOUS (duplicate definition) = STOP
R4  WINDOW_MIN=30; rsh cron_classify.sh APP WINDOW_MIN
                                                   # CURRENT_ACCOUNT_CRONTAB_CLASSIFICATION_COMPLETE covers this account's crontab ONLY; ALL_PRODUCTION_CALLERS_ACCOUNTED is always NO (see G7)
R5  ELOG=$APP/error_log; MODE=mark; rsh errlog.sh APP ELOG MODE        # record ELOG_STATE=...
R6  rsh export_daily.sh APP > "$PWD/daily.tar"     # copy of data/daily; never modifies production
    export W REL
    DAILY_TAR=$PWD/daily.tar EXPECT_MIN_SYMBOLS=<n> EXPECTED_SYMBOLS_FILE=<file> bash ./readiness.sh
                                                   # READINESS_OK. Needs a real coverage basis: the symbols file must be non-empty, newline-terminated, one [A-Z0-9]{2,12} symbol per line, no duplicates.
```
Stop on any non-pass line. R3 output prints no secret values; never paste raw cron lines or log text into tickets.

## Gate G7 - caller checklist (before any token migration) [owner]

`cron_classify.sh` cannot see the following. Account for each in writing, with no tokens or URLs copied into the record:

1. cPanel Cron Jobs of **every** user on the account, and any hosting-provider/root/system cron (`/etc/cron*`) - ask the host.
2. systemd timers or provider schedulers.
3. External schedulers or monitors that call `update.php`, `scan.php` or `api.php` (uptime monitors, cron-as-a-service, CI schedules, webhooks, other servers).
4. Browsers, bookmarks, PWA instances and desk users that call with a query-string token (`?t=`).
5. CDN/proxy health checks.
6. The web server's raw access log for `update.php`/`scan.php`/`api.php` over a representative period: list client identities and whether the query string carried a token. Review inside cPanel; do not export lines containing tokens.

Token migration is not approved until every caller found is accounted for or retired.

## Block B - backup (needs G1, G2, G3, G5) [CLOSES SITE] [WRITES only inside the new backup folder]

```
B1  BK=$BKROOT/rc3-iso1-$(date -u +%Y%m%d-%H%M%S)
    DRAIN_SECONDS=<integer >= L + M and >= 30, at most 1800>
    MAX_CLOSED_SECONDS=<integer >= DRAIN_SECONDS + 60, at most 3600>
B2  rsh backup.sh APP BK BASE_ALL DRAIN_SECONDS MAX_CLOSED_SECONDS
                                                   # BACKUP_VERIFIED ... and SEAL_SHA=<64 hex>. Record BK and SEAL_SHA.
```
The backup is **content-consistent and quiesced by atomic rename; it is not a filesystem point-in-time snapshot.** It is published (renamed from `.incomplete`) only after the before/after manifests match, the archive verifies and a restore rehearsal passes. A folder ending in `.incomplete` is never a verified backup.

## Block S - upload and stage (needs G6) [WRITES only inside $BK]

```
S1  SEAL_SHA=<value recorded at B2>
S2  scp "$DL/$PLAN_ISO_TGZ_NAME" "$PROD:$BK/release.tgz"          # owner action, to the sealed backup folder only
S3  rsh stage.sh APP BK SEAL_SHA REL CHG NEW_TEN UNCH_TEN LINT PHP PHP_EXPECT      # STAGE_VERIFIED
```

## Block D - deploy (needs G8, and a still-valid G3) [CLOSES SITE]

```
D1  rsh deploy.sh APP BK SEAL_SHA REL CHG LINT PHP PHP_EXPECT DRAIN_SECONDS MAX_CLOSED_SECONDS       # DEPLOY_VERIFIED
D2  MODE=since; ELOG_STATE=<recorded at R5>; rsh errlog.sh APP ELOG MODE ELOG_STATE
                                                   # CLEAN_OF_FATALS_SINCE_MARK required; UNVERIFIED/NEW_FATAL_ERRORS/UNAVAILABLE is not a pass
```
The ten-file swap happens while the folder is closed; one rename reopens it, so requests never see a mixed release. If any verification fails after the swap starts, the site is left CLOSED on purpose.

## Block X - rollback (needs G9) [CLOSES SITE if open]

```
X1  TAKEOVER_STALE=<stamp printed by the refusal, only if a dead owner's lock is reported>   # explicit, per stamp; never automatic
X2  rsh rollback.sh APP BK SEAL_SHA CHG DRAIN_SECONDS MAX_CLOSED_SECONDS TAKEOVER_STALE        # ROLLBACK_VERIFIED
```
Rollback restores only the ten replaced files and refuses an unknown state. It never restores runtime data. Not time-gated.

## Block Y - reopen after an interrupted run (needs G9)

```
Y1  rsh reopen.sh APP BK CHG LINT PHP BASE_ALL OLD_TEN NEW_TEN UNCH_TEN SEAL_SHA TAKEOVER_STALE   # REOPEN_VERIFIED
```
Reopens only a uniform, verified state (all ten baseline, or all ten ISO1 with lint ok). Mixed or unknown: refused, use block X.

## Stop conditions

Any line beginning `STOP:`, `NOTHING EXECUTED`, `INSPECT_FAILED`, `INSPECT_AMBIGUOUS`, `READINESS_FAIL`, `drain model UNVERIFIED`, `time gate:`; a missing pass line; a non-zero exit. Do not retry a different way; report it.

## What this runbook does not authorize

Production deployment remains unauthorized. No token migration, no configuration or cron change, no notification test, and no deployment is authorized by any text here.
