# NEPSE Desk RC3 (candidate 20261201-iso1, staging notification isolation): Release Report

Prepared Tue 2026-12-01 (NPT). Candidate: `nepse-combined-rc3-20261201-iso1.tar.gz`

**Archive SHA-256:** `0942c6ec76db1b1ce95d03991dd4910a91cd75fa033f7fc8b6378398f4c8f15f`
(Calculated with `sha256sum`, and again independently with Python `hashlib` after extracting the archive and checking all 20 shipped files against `MANIFEST.txt`. Both agree.)
**Archive size:** 249,655 bytes. **Test bundle:** `rc3-iso1-test-bundle.tar.gz`, 464,812 bytes, SHA-256 `a32d10542d7dfc038fbdde5994ca31caa7e182db96e316e582c5f334c3a246b8`.
**Previous RC3 candidate, preserved unchanged (superseded for staging because it lacks the mail guard):** `231f3c21006ad8c6341f06b7d36fd4f4cc15d1bcd3416f2246a38474ae89c870`.
**Superseded RC3 archives (do not deploy):** `dfba00e4050dbe2fd72aa739f93fa1e624b3ee45c0be25d5a12af7dc28adf248` (first build, four blockers) and `fcd6a091b6fce2c9f9b274f05fd0ec58938e89b7869a5719cf4ee121a3f40271` (round 2; its two open issues are fixed in section 0a).
**RC2 archive preserved, unchanged:** `6ca9fa6d447fb485726ed64828efd74dc61eca70dbe223fcd481c90e2eccb62a`

**Verdict: staging GO (staging only). Production: NO-GO until the staging gates in section 6 pass.**
Nothing here was run against, or installed on, staging or production. Everything below was verified only in an offline, isolated sandbox.


## 0b. Staging notification isolation (this candidate, `-iso1`)

**Complete delivery inventory (every external notification path in the source):**
| Path | Where | Now behind |
|---|---|---|
| E-mail from the notification engine | `notify.php` `nd_notify_deliver` to `nd_mail()` | `ND_MAIL_DISABLE`: status `disabled`, never `sent`, no retry queue |
| E-mail log wrapper | `lib.php` `nd_mail()` | returns `false`, logs `ok:false, disabled (ND_MAIL_DISABLE)`; no `mail()` call |
| Direct `mail()` in the `test_email` API action | `api.php` | now calls `nd_mail()`; with the switch on it answers **503** `{ok:false, sent:0, disabled:true, error:"mail_disabled"}` before the rate limit is spent, audited as `mail.test_refused` |
| Web push (notifications, `push_test`, `nd_push_all`, `nd_push_user`) | `lib.php` `nd_push_send`, `nd_push_all`; `notify.php` `nd_push_user`; `api.php` `push_test` | `ND_PUSH_DISABLE`: nothing sent, subscriptions and push logs untouched (previously `nd_push_user` still wrote log rows), status `disabled`, `push_test` answers 503 |
| Scanner phone alert to ntfy.sh (two sites in `scan.php`) | `scan.php` | now `nd_ntfy_send()`, blocked by `ND_PUSH_DISABLE` (it is a push channel; it was previously unguarded) |
| Market-data GETs (`nd_http_get`, `nd_multi_get`) | `lib.php` | not notifications; unchanged |

**Single choke points (defence in depth):** the only `mail()` call is inside `nd_mail_deliver()` (guarded again); the only web-push POST is `nd_push_post()` (guarded again); the only ntfy POST is `nd_ntfy_send()`. A source-audit test (PHP tokens) fails if a second `mail()`, curl POST or ntfy site appears.
**Fail-closed values:** `nd_flag_on()`: the guard is ON when the constant is defined with anything except an explicit off value (`false`, `0`, `''`, `'0'`, `'false'`, `'no'`, `'off'`). So `true`, `'true'`, `1`, `'1'` and `'yes'` all disable; a typo such as `'ture'` also disables.
**Switches are independent:** `ND_MAIL_DISABLE` does not disable push and `ND_PUSH_DISABLE` does not disable e-mail (tested both ways). `update.php?kind=check` now reports both (`mail.disabled`, `push.disabled`).
**CLI mail sink kept as an additional safeguard, not the protection:** the tests run with a sendmail stub that records invocation; with the switch on the stub is never invoked, with it off (control) it is.
**Not changed:** production config, files, cron or data; no VAPID credentials or subscriptions were created, copied or read (the tests generate throw-away keys inside a temporary sandbox). Note that `nd_vapid()` still creates a new VAPID key pair in the staging data folder the first time `push_key` is requested, even with push disabled; that key is staging's own and nothing is sent with it.

**Source changes in this candidate (5 of 20 files vs the previous RC3):**
- `lib.php`: `nd_flag_on`, `nd_push_disabled`, `nd_mail_disabled`, `nd_test_deliver` (test recorder, active only in a test config), `nd_mail_deliver`, `nd_ntfy_send`, `nd_push_post`; `nd_mail()` and `nd_push_send()` use them.
- `notify.php`: `disabled` delivery statuses for push and e-mail; `nd_push_user()` returns at once when push is disabled.
- `api.php`: `test_email` guard and routing through `nd_mail()`; `push_test` guard.
- `scan.php`: the two ntfy blocks replaced by `nd_ntfy_send()`.
- `update.php`: diagnostics report `mail.disabled`.
No strategy, gate, threshold or data-validation code changed. Test infrastructure changed: `tests/rc3/run.sh` (sendmail sink stub, per-request test flags file read only by the generated sandbox config), `tests/rc3/unit.php` (+17 tests), `tests/rc3/httpsuite.py` (+2 tests), `tests/rc3/mutate.py` (+7 mutants).

**Tests added:** control case (nothing disabled: push and e-mail are attempted, so zero-counts are meaningful); push-only, mail-only and both disabled (recorders prove no mail, push or ntfy function is called, status `disabled`, subscriptions byte-identical, no push log, mail log never `ok:true`); eight value variants (`true`, `'true'`, `1`, `'1'`, `'yes'` disable; `false`, `'false'`, `0`, `''` do not); `nd_push_user/all/send/post` no-ops; ntfy blocked; the real `mail()` path with the sendmail sink; the source audit; HTTP `test_email` (enabled control reaches the sink once; disabled with `true`, `'true'`, `1` returns 503 and the sink count does not move; the push switch does not disable mail); HTTP `push_test` and diagnostics. Mutants M23 to M29 (guards removed, API guard ignored, ntfy unguarded, non-strict flag, `nd_push_user` touching data, wrong status) are all killed.

**Exact staging configuration requirements** (a staging-only `config.php`; never a copy of production):
```
define('ND_PUSH_DISABLE', true);   // no web push, no ntfy post, subscriptions never touched
define('ND_MAIL_DISABLE', true);   // no mail() call anywhere; test_email answers 503
// leave NTFY_TOPIC empty; leave ALERT_EMAIL empty or a staging mailbox (not used while mail is disabled)
// never define ND_TEST_FAULTS or nd_test_today (test sandboxes only)
```
Plus: its own `NEPSE_SECRET/TOKEN/SETUP`; no production `vapid.json`, `push_subs.json`, `users.json`, `sessions.json` or any `u/<id>/push_subs.json` in the staging data folder; a mail sink as a second layer (cPanel: no mail routing, or `sendmail_path` pointed at a script that discards input); `ND_TRUSTED_PROXIES` for staging's own proxy only. First checks after install: `update.php?kind=check` must show `mail.disabled:true` and `push.disabled:true`; then `test_email` as administrator must answer 503 `mail_disabled`, and `push_test` 503 `push_disabled`.

## 0a. Round 3: two issues found in the round 2 archive (resolved)

**Issue 1, provider daily data could enter Daily/Weekly inputs after 15:05.** Fixed in `engine.php` and `engine_pos.php`.
- `nd_eng_completed_daily($D, $now, $official)` now has two rules. **Provider data** (`nd_history`, `$official=false`): any bar dated today or later is dropped at every time of day, so provider data supplies only sessions before today. **Official data** (`nd_daily_read`, `$official=true`): the time rule is kept (a bar dated today counts only on a trading day after 15:05; future bars never).
- One shared source, `nd_eng_daily_input($sym, $now)`: the official history when readable, otherwise provider history without today. It is used by stock decisions (`nd_eng_stock` fallback branch), the NEPSE regime (`nd_eng_regime($live, $now)` now takes the clock; its weekly series derives from the same input), position structure (`nd_pos_structure`) and ATR sizing (`nd_pos_size`).
- Result: between the close and the official upload, every Daily/Weekly input, the regime, ATR and sizing use the previous completed session. Only the official upload, and only after 15:05, adds today's candle. A corrupt or quarantined official history still stops the stock with a visible analysis error.
- Tests (app `rc3_completed.php`, now 17 cases): at 10:00, 12:30 and 15:10 before the official upload, a provider crash candle dated today changes neither the Daily input nor the stock decision (no official file), nor the regime, nor position sizing. A three-phase proof shows the previous session is preserved at all three clock times before the upload; after the official upload the input moves to today only at 15:10 (not at 10:00 or 12:30) and the stock output changes. The old `dataready` completion-rule case now says explicitly that it covers official data and gains a provider assertion.

**Issue 2, future-dated stored history.** Fixed in `lib.php`. The 90-day tolerance is removed: `nd_daily_state()` calls `nd_daily_check_rows($j['b'])` with no slack, so a bar dated after today (Nepal date) is `corrupt` (`future_date:<row>`). A bar dated today is valid history; the engine decides whether it counts. Simulated dates use an injected clock, `nd_today_ymd()`, which honours `$GLOBALS['nd_test_today']` only when the config defines `ND_TEST_FAULTS` (test sandbox configs only; the production config never does). Tests: today accepted; tomorrow, 30 days and 90 days ahead rejected; an upload dated tomorrow refused; the injected clock behaves as designed; and a static check that no slack remains. The `dataready` Christmas case now injects `nd_test_today`, and the app and phase0 sandbox configs gained `define('ND_TEST_FAULTS', true)` (test infrastructure only).

**Round 3 mutants (M18 to M22), all killed:** provider time rule in the stock fallback, in the regime and in the shared position input; no filter on provider input; the 90-day tolerance restored. M7 and M8 were re-pointed at the new code and are still killed.

## 0. Round 2: the four release blockers (resolved in the separate RC3 workspace only)

Strategy, gates and thresholds are unchanged. RC2 and the approved 30 November baseline were not touched (RC2 archive hash re-verified, RC2 release folder re-verified against its own `SHA256SUMS`). Files changed in this round: `lib.php`, `engine.php`, `engine_pos.php`, `update.php`, `users.php`, `api.php`, `index.php`. `scan.php` is unchanged in this round (it already calls `nd_daily_append_bar()`; only that function's behaviour changed).

### Blocker 1: daily-history integrity (F13), `lib.php`
- `nd_daily_state()` now validates **every** stored bar through `nd_daily_check_rows()`: exactly six fields, real calendar date, strictly increasing dates (duplicates and out-of-order are named), integer or float finite numbers (numeric strings and null refused), and `nd_bar_check` OHLCV consistency (including positive prices and positive volume). Any bad row makes the file `corrupt`; the engine and ordinary uploads refuse it. A symbol mismatch inside the file is also `corrupt`. A bar dated after today is `corrupt` (round 3 removed an earlier 90-day read tolerance).
- `nd_daily_integrity_set()` returns `false` unless the quarantine was written under the `daily_integrity` lock and read back. If it cannot be persisted, the symbol is still refused for the rest of the process, the commit path moves the doubtful file aside (`.quarantined.<time>`), and the ingest result carries `quarantine_not_persisted`. It never reports a quarantine it could not persist. An unreadable quarantine map fails closed for every symbol and is never overwritten blindly.
- `nd_daily_integrity_clear()` reads the map **inside** the acquired lock, checks lock and write results, and verifies by read-back. `nd_daily_ingest` no longer reports a repaired symbol as written when its quarantine could not be cleared (`written_but_quarantine_not_cleared`).
- The engine now throws a visible `NO DATA` / `analysis_error` for a corrupt or quarantined official history instead of silently using another source.

### Blocker 2: completed-candle invariant, `lib.php`, `engine.php`, `engine_pos.php`
- Caller trace: `nd_daily_append_bar()` has exactly one caller, `scan.php` (about line 137), reached only in closeMode (`--close`, `?close`, or an unforced run after 15:03). It used to append that day's candle to the official history, where the engine counted it (`engine.php` used every bar, with no filter).
- Fix: the scanner's candle goes to a **separate provisional store** (`data/daily_prov/<SYM>.json`). It is never in `data/daily`, never returned by `nd_daily_read`/`nd_daily_state`, and is deleted (with the reconciliation logged) when the official upload for that date arrives. Statuses: `stored_provisional`, `already_official`, `skipped_unverified_source`, `rejected`, `busy`, `write_failed`. Legacy files that carry a `provisional` marker are stripped on read.
- Engine and position engine apply the completed-candle rules described in section 0a (official data: time rule; provider data: today never). The ATR change in `nd_pos_size` is a behaviour extension for consistency; no threshold changed.
- Consequence to know: Daily/Weekly structure now follows the **official** end-of-day upload, not the scanner's candle. Between the close and the official upload every decision, the regime and position sizing use the previous completed session.
- Not re-audited in this round: the separate breakout-watch seed (`bars.json`) and the chart display candle. Neither feeds the mandatory BUY gates as traced, but that is a limit of this review.

### Blocker 3: update API, `update.php`, `lib.php`
- `bars_seed`: every row and number is validated first (`nd_bars_seed_check`: at most 60 rows, six fields, real increasing dates, finite numbers, OHLC consistency, non-negative volume, positive e50/e100, bounded `n`/`sec`). One bad symbol rejects the whole request; nothing is written.
- `upsert`: price rows must carry the same symbol as their outer key; journal entries follow a strict schema (`nd_journal_entry_check`: real date, not future, not older than 3 years; the entry is an object with an allowlist `kind/text/signals_issued/closes/stale`, or a plain sentence stored as a note; bounded sizes; no control characters; at most 200 entries per day); `levels_meta` has an allowlist (`as_of, generated, sources, risk_per_trade_npr, market, breakouts`); the **final merged** SMC document is validated (300 KB cap per document).
- Every `nd_lock()` result is checked before reading or writing. Every write goes through `nd_write_verified()` (write, then read back). A file is listed in `written` only after that succeeds; otherwise it appears in `rejected.files.<name>` as `write_failed` or `busy_try_again`.
- Response contract: 200 `ok`; 207 `partial` (something written, something rejected); 422 `rejected`; **503** when nothing was written and every reason is server-side (`busy_try_again`, `write_failed`). `ok` is true only when nothing was rejected. The alert mirror uses the same rules (503 on a busy lock or failed write; 207 when malformed records were ignored).
- One pre-existing latent fault was found and fixed on the way: `nd_public_journal()` would crash on a string entry.

### Blocker 4: session revocation, `users.php`, `api.php`, `index.php`
- `nd_sessions_revoke()` never touches the session file without the lock, returns `false` on lock failure, write failure or a read-back that still shows a revoked session, and otherwise returns the number ended. The current device's session is kept; every other session of that account goes.
- `nd_user_set_password()` revokes first; if that cannot be done safely the password is **not** changed and the caller gets `sessions_not_revoked` (HTTP 503). After saving it re-reads the account (a swallowed busy lock is reported as `not_saved`) and revokes again to catch a sign-in made meanwhile. Own-password change keeps the current session; an administrator reset ends all of the target's sessions. The forced-change page in `index.php` now shows the error instead of continuing.

### Round 2 tests
- New RC3 unit tests: 42 (corrupted middle bars of 17 kinds, quarantine set/clear lock and write failures, 8-process concurrent integrity-map updates, set-versus-clear concurrency, provisional store, completed-candle rule, revoke and password faults). RC3 unit total 87.
- New RC3 HTTP tests: 7 (bars_seed, upsert, files/alerts, own-password and reset faults; exact status and body semantics). RC3 HTTP total 25.
- New app case file `rc3_completed.php`: 7 cases (a crash or spike candle dated today, in the official file or the provisional store, changes nothing and cannot create a BUY; the same candle is used once the session is complete).
- Replaced old F5 tests (they asserted appending into history): 5 rewritten for the provisional store. Fault hooks (`lock_fail_<key>`, `write_fail_<name>`) exist only when a test config defines `ND_TEST_FAULTS`; the production config does not.
- Round 2 mutants (`tests/rc3/mutate.py`, run on throw-away copies, never `site/`): M7 engine without completed-candle filter, M8 last-bar-only validation, M9 integrity_set claims success without lock, M10 scanner appends to official history, M11 update lists failed write as written, M12 bars_seed unvalidated, M13 price symbol mismatch allowed, M14 revoke without lock, M15 password changed despite failed revoke, M16 update ignores failed lock, M17 journal unvalidated. **11 of 11 killed.**
- Existing tests whose expectations changed: the corrupt-stock engine cases now see a loud `analysis_error` through the new corrupt-history path (same expectations as before, no edit needed once the future-date slack was added); nothing else was edited.

## 1. Boundaries kept

No cPanel, production, staging or cron access. No upload, install, deploy, commit or push. No `scan.php` run against real data and no market-data fetching. Tests ran inside a network namespace with loopback only, a dummy config, a mail stub and a frozen clock.
- The one `scan.php` web request the HTTP suite makes carries a wrong token, so it is refused before any scan starts.
- The phase0 scanner cases run `scan.php` as a child process against synthetic data, with intraday structure mocked (as in RC2).
- `site/` was fingerprinted before and after every suite, and it never changed.

## 2. Files changed from RC2 (7 of 20)

`api.php`, `desk.html`, `index.php`, `lib.php`, `scan.php`, `update.php`, `users.php`.
Unchanged: `engine.php`, `engine_pos.php`, `dq.php`, `notify.php`, `.htaccess`, `sw.js`, `manifest.json`, `offline.html` and all icons.
The SMC strategy, the mandatory engine gates and every engine threshold are untouched, and no thresholds were tuned. The RC2→RC3 diff is `rc2-vs-rc3-20261201.diff`.

## 3. Confirmed defects fixed

| ID | Defect (RC2) | RC3 fix | Evidence |
|---|---|---|---|
| F3 | Legacy A-setup/breakout rules assumed a fill and sent stop/TP1/TP2/BE/time-exit alerts for trades nobody took | The assumed-trade state is retired. The scanner keeps only an informational `seen` marker, and `a_stop`, `a_tp1`, `a_tp2`, `a_mss_exit`, `a_confirm` and `bo_stop/be/target/time` can no longer be sent. Old `tracked`/`bo` state is purged. Zone-touch wording says "legacy hint, NOT a BUY". Real positions are still managed by the position engine, and engine alerts are unchanged. `desk.html` labels old stored alerts "Retired legacy alert". | phase0 `rc3_legacy` ×4, `rc3_position` ×1 (real stop alert still delivered once) |
| F4 | Read-back only counted bars. A failed write was not rolled back and could leave doubtful history. | Exact verification (hash of stored bars against the validated bars). On mismatch the previous file is atomically restored and the restore is verified. A new symbol's unverified file is removed. If restore also fails, the symbol is quarantined (`daily_integrity.json`), reported as `critical_integrity_failure`, and never read as valid. Only an explicit revision can repair it. | unit F4 ×6 (forced faults via `ND_TEST_FAULTS`, defined only in the test config) |
| F5 | The scanner appended daily bars directly, bypassing validation, backup and lock. An unverified fallback source could overwrite trusted history. | (Round 2) The scanner's end-of-day candle is stored only in a separate provisional store, only when ShareSansar-confirmed and Merolagani agrees, under a lock with read-back; it is never in the completed history, never replaces a stored date and never creates history. The official upload reconciles and removes it. See section 0, blocker 2. | unit B2 ×9, app rc3_completed ×7 |
| F8 | `update.php` returned `ok:true`/200 when nothing was accepted, and reported levels as written | One response contract: `{ok, status ok\|partial\|rejected, written, unchanged, rejected{files,levels}}`. HTTP is 200 (all accepted), 207 (partial) or 422 (nothing accepted). Rejections never write the levels document. Identical documents are reported as `unchanged`. Unknown file names are reported. Alert-mirror and `daily_push` use the same contract. | HTTP F8 ×4, F10 daily key |
| F9 | Successful `update.php` writes were not audited and shared files were not schema-checked | Every successful branch (bars_seed, upsert, files, alerts mirror) is audited with counts and reason codes only. Rejections are audited as `data.update_rejected`. `nd_shared_validate()` checks lists, breakouts, config, prices, smc and live. The same checks apply to the administrator push, with `rejected_files` returned. The token boundary is unchanged. | HTTP F9 ×3 (no token or payload in the audit) |
| F1 | Throttling keyed on `REMOTE_ADDR` only | Proxy-aware client address. `X-Forwarded-For` is trusted only when `REMOTE_ADDR` is in `ND_TRUSTED_PROXIES` (exact or CIDR, v4/v6) and is read right to left. Malformed or all-trusted chains fall back to `REMOTE_ADDR`. The audit log records the real client. With no config, behaviour is identical to RC2. | unit F1 ×9, HTTP spoof test |
| F11 | The deny-all `.htaccess` failure was silent, and the mere presence of a file counted as protection | A failed write is logged (`write_failed`). States are `unknown`, `outside_web_root`, `deny_file_present_unverified` and `unprotected`, and the code never claims "protected". An `.htaccess` that doesn't deny is reported `unprotected`. Diagnostics show `verified_by_http:false`. | unit F11 ×4, HTTP diagnostics |
| F10 | Wrong update tokens and daily upload keys were unthrottled and unaudited, and failed logins weren't audited | Per-source throttle (5 failures, 15 min) for `update.php`, the `scan.php` web trigger and `daily_push`, answering 429 with `Retry-After`. There is no global or per-account counter, so one source can't lock the real caller out. Failures are audited (at most 10 per source per hour), never with the secret. Failed logins are audited. A lock expires by itself and a success clears the counter. | unit F10 ×5, HTTP ×3 (recovery after expiry) |
| F12 | No staging kill switch for push | `ND_PUSH_DISABLE=true` sends nothing, drops no subscription and writes no log row. A data folder bound to a different VAPID subject is refused. Production behaviour is unchanged when `NEPSE_PUSH_SUBJECT` matches. | unit F12 ×5 (separate processes) |
| F6 | A revision could silently shrink stored history | A shrinking revision needs `confirm_shrink=true` (admin push only). The upload-key path ignores revision flags. | unit F6 ×3, HTTP F6 |
| F7 | The gap rule used calendar days and could reject holiday closures | It counts missing trading sessions by the NEPSE calendar (maximum 8). A closure listed in `holidays.json` is not a gap, and an unexplained gap counts as sessions (conservative). | unit F7 ×3 |
| F13 | An unreadable or corrupt history was treated as empty | States are `absent`/`ok`/`corrupt`/`quarantined`. A corrupt history is refused for ordinary uploads, never read as valid, and only an explicit revision replaces it. (Round 2) Every stored bar is validated, and the quarantine map is fail-closed (section 0, blocker 1). | unit F13 ×3, B1 ×30 |

(The brief has no F2.)

### Status of every finding (F1 to F13), with code references

"Fixed" means fixed and tested in the offline sandbox. Items marked "staging" also need the real-host check in section 6.

| ID | Status | Where (file: function) |
|---|---|---|
| F1 | **Partially fixed.** The code is fixed and tested; it takes effect only once `ND_TRUSTED_PROXIES` is set for the real host (staging) | `lib.php`: `nd_client_ip`, `nd_ip_in_list`, `nd_trusted_proxy`, `nd_client_id`, `nd_throttle_keys`; `users.php`: `nd_audit` (real client in `ip`) |
| F2 | **Not applicable.** The brief has no F2 | none |
| F3 | Fixed | `scan.php`: `$LEGACY_MANAGE` and `$add`, the `seen` block, `unset($st['tracked'], $st['bo'])`; `desk.html`: `RULES` labels |
| F4 | Fixed | `lib.php`: `nd_daily_commit`, `nd_daily_state` (`$ignoreQuarantine`), `nd_daily_integrity_set/clear`, `nd_fault` |
| F5 | Fixed (round 2: provisional side store; staging: one supervised scanner run) | `lib.php`: `nd_daily_append_bar`, `nd_daily_prov_*`; `scan.php`: daily append call site; `engine.php`/`engine_pos.php`: `nd_eng_completed_daily` |
| F6 | Fixed | `lib.php`: `nd_daily_validate` (`$confirmShrink`), `nd_daily_ingest`; `api.php`: admin push passes `confirm_shrink`, `daily_push` never revises |
| F7 | Fixed, with a calendar-completeness dependency (item 4 in section 5) | `lib.php`: `nd_daily_missing_sessions`, `nd_daily_validate`; uses `engine.php`: `nd_cal_is_trading` (unchanged) |
| F8 | Fixed | `update.php`: `nd_resp` and every write branch; `api.php`: `daily_push` response |
| F9 | Fixed | `update.php` (audit per branch), `lib.php`: `nd_shared_validate`, `nd_levels_filter`; `api.php`: admin push validation and `rejected_files` |
| F10 | Fixed | `lib.php`: `nd_secret_gate/fail/ok`, `nd_throttle_keys` (scopes `tok`, `dkey`); callers in `update.php`, `scan.php` (web branch), `api.php` (`daily_push`); `users.php`: `nd_login`; `index.php`: setup and legacy login audits |
| F11 | **Partially fixed.** Reporting and logging are fixed; real protection can't be proven offline (staging, mandatory) | `lib.php`: `nd_data_exposure`, `nd_data_guard`; `update.php`: `kind=check` diagnostics |
| F12 | Fixed (staging needs its own config) | `lib.php`: `nd_push_disabled`, `nd_push_identity_ok`, `nd_push_send`, `nd_push_all`, `nd_push_subject` |
| F13 | Fixed (round 2: full-row validation, fail-closed quarantine) | `lib.php`: `nd_daily_check_rows`, `nd_daily_state`, `nd_daily_integrity_set/clear`, `nd_daily_ingest`; `engine.php` line 117 to 118 |

### Further defects found in the remaining audit (B) and fixed

- **B1, session survived a password change or reset.** `nd_user_set_password` now ends all other sessions for that account, and your own device stays signed in. A successful self-change is audited. Tested over HTTP for both a self-change and an administrator reset.
- **B2, `notify_test` had no rate limit.** It sends a real push or email on every call. It is now limited to 10 per hour per user, with refusals audited.
- **B3, `position_update` did not notify the engine** (stop, target or manual close). It now calls `nd_engine_touch`. The RC2 static test expected 3 call sites and now expects 4.
- **B4, audit `ip` was the proxy address.** It now records the real client, using F1's resolution.
- Defects in my own new code, caught by the new tests before release: `realpath('')` made the command line look "outside the web root", and a repair of a quarantined history was rolled back by its own read-back.

### Source audit coverage (B), stated honestly

- **Read in full:** every write branch of `api.php`: daily_push, daily_key, push*, levels_review, config, lists, test_email, position_*, cash_add, notifications, notify_*, people_*, audit, admin_*, my_password.
- **Reviewed for write, lock and mail safety only:** `notify.php` (writes locked and merged, the mail subject is base64-encoded, no header injection) and `engine_pos.php` (all writes under locks, cash ledger locked).
- **Reviewed for sinks, not logic:** `desk.html` (no `innerHTML`, `eval` or `document.write`; the DOM is built with `createElement`, and `localStorage` is wrapped in try/catch). The JS decision logic was not re-derived line by line.
- **Not re-derived:** MSS internals and `dq.php`'s computation (it has no writes). They rely on the existing SMC, MSS, phase0 and DQ suites, all green.
- **Scanner:** the legacy rules, state purge, position alerts and the daily append were read and tested. The engine alert path is covered by the existing phase0 cases. No new defects were found there beyond F3 and F5.

## 4. Test results (final tree, final run)

| Suite | Passed | Failed | Skipped |
|---|---|---|---|
| SMC php unit / provenance | 25 / 4 | 0 | 0 |
| SMC js analysis / parity / weekly parity | 31 / 8 / 7 | 0 | 0 |
| SMC render / rapid-switch / load-cal | 297 / 19 / 50 | 0 | 0 |
| SMC render mutation (see below) | 6 of 6 killed, 0 survived | 0 | 0 |
| Round 2, 3 and isolation mutation (`tests/rc3/mutate.py`) | 23 of 23 killed, 0 survived | 0 | 0 |
| Phase 1 (tasks 1–3) | 103 + 33 + 226 = 362 | 0 | 0 |
| Phase 0 | 133 | 0 | 1 |
| App | 208 | 0 | 1 |
| App, `dq.php` removed (variant) | 177 | 0 | 5 |
| Storage / state (RC13) | 46 / 7 | 0 | 0 |
| RC2 regression (unit 57, HTTP 19) | 76 | 0 | 0 |
| **RC3 new** (unit 104, HTTP 27) | **131** | 0 | 0 |
| PHP lint (php 8.3.6), 10 files | clean | 0 | 0 |

**Total: 1,581 passed, 0 failed, 7 skipped** (previous candidate 1,563; round 2 was 1,542; the first RC3 run was 1,479). 29 mutants in all (6 + 23) are killed; those kills are not counted in the passed total. Counts include the `dq.php`-removed variant of the app suite, which re-runs the same cases.

**Skipped, with reasons (none unexpected):**
- 1 in phase0: the RECOVERY-regime case. No deterministic synthetic index reads as RECOVERY, so only the rule constants are checked.
- 1 in app: the `[NODQ]` check, which only runs in the `dq.php`-removed variant.
- 5 in the app variant with `dq.php` removed: the `[DQ]` check and the four `dq.php`-dependent F9 hardening cases, skipped by design when `dq.php` is absent. They all ran and passed in the normal app run.


### Mutation test results (complete, from the final run)

Each mutant is a deliberate break in the chart rendering. A mutant is "killed" when the suite fails because of it, which is the desired outcome.

| Mutant | Result | Suite outcome with the mutant applied |
|---|---|---|
| M1 BOS/CHoCH line drawn one candle late and 4px low | KILLED | render.test.js: 256 passed, 41 failed (of 297 checks) |
| M2 order block drawn 3px too low | KILLED | render.test.js: 289 passed, 8 failed (of 297) |
| M3 forming candles treated as complete by the renderer | KILLED | render.test.js: 292 passed, 5 failed (of 297) |
| M4 FALLBACK zone drawn like a genuine SMC zone | KILLED | render.test.js: 294 passed, 3 failed (of 297) |
| M5 swing label drawn on the wrong candle | KILLED | render.test.js: 263 passed, 34 failed (of 297) |
| M6 previous symbol's structure summary left on screen while the next symbol loads | KILLED | rapid-switch test (AAA to BBB, stale response arrives last): 18 passed, 1 failed (of 19) |

M6 was cut off in the earlier summary line. It is killed by the rapid-switch suite, not the render suite. The unmutated suites pass in full (297 render, 19 rapid-switch).

### PHP version limits

- **Lint was run with PHP 8.3.6 only. PHP 8.2.36 was requested but is not installed in this sandbox and there is no network to fetch it, so a PHP 8.2.36 lint has NOT been run.** Run `php -l` on all 10 PHP files with the 8.2.36 binary as the first staging step.
- All tests ran on **PHP 8.3.6**. The staging host runs **PHP 8.2.36**, which is not installed here, so **nothing was run on 8.2**.
- A text search of the 10 PHP files found none of the PHP 8.3-only features (`json_validate`, `mb_str_pad`, typed class constants, `#[\Override]`, `str_increment`, `Randomizer`), and nothing from 8.4. This lowers the risk but is not proof.
- PHP 8.3 is a superset for the syntax used, so a lint pass on 8.3 does not prove an 8.2 parse. Run `php -l` on every file with the staging PHP 8.2.36 binary as the first staging step.
- Behaviour that could differ by build and was not exercised on 8.2: `random_bytes`, OpenSSL EC signing and ECDH (push encryption), `inet_pton` for CIDR matching, and `flock`. Real push delivery was not tested at all.
- The `ea-php82` handler on cPanel may differ from the CLI binary used by cron, so check both.

**Never claimed as run:** HTTP protection of the data folder (not testable offline), real push delivery, real mail delivery, real ShareSansar/Merolagani fetches (the scanner append is unit-tested with synthetic bars), any cPanel or LiteSpeed behaviour, and the real proxy topology.

**Changed test expectations (intentional):**
- `gap_over_12_days` is now `gap_over_8_sessions` (F7).
- The five old F5 tests that asserted appending into history were rewritten for the provisional store (blocker 2).
- The M5 static count of `nd_engine_touch` call sites in `api.php` goes from 3 to 4 (B3).
- No phase0, app, SMC or storage expectation was edited.

## 5. Remaining unresolved items (need a decision or staging evidence; none is a known bug in the delivered behaviour)

1. **Proxy topology (F1).** `ND_TRUSTED_PROXIES` is empty by default, so real clients behind a shared proxy still share one throttle bucket until it is set. The correct value depends on the host (direct cPanel, LiteSpeed or Cloudflare), which I can't see.
2. **Data-folder protection (F11)** can only be proven by an HTTP request to the deployed server.
3. **Push identity (F12).** Production needs `NEPSE_PUSH_SUBJECT` in `config.php` (or `sub` in `vapid.json`). The first send writes that subject into `vapid.json` once, as a binding. Confirm the value you want.
4. **Holiday completeness (F7).** The calendar is only as complete as `holidays.json` plus the built-in list. If NEPSE closes for a day not listed and an upload spans it, the upload is rejected conservatively. The fix is to add the date to `data/holidays.json`.
5. **Notification e-mail recipients.** `notify_prefs.email_to` accepts any valid address (up to 5 per user), so a trader can direct their own alert emails to a third party. This is a policy decision, not changed here.
6. **Query-string token bridge.** `ND_ALLOW_QUERY_TOKEN` is still off by default. A scheduled task whose fetcher can't send the `X-NEPSE-Token` header would be refused. Verify the caller can send headers in staging.
7. **Audit log growth.** Failed-token auditing is capped at 10 per source per hour, but a distributed guesser still grows the monthly audit file. Review it during staging.

## 6. Staging validation steps and safety restrictions (production gates)

**Safety restrictions for staging:** use only the staging site and its own `config.php` and data folder; never copy production data, `vapid.json`, `push_subs.json`, `users.json` or `sessions.json`; keep `ND_PUSH_DISABLE=true` for the whole validation; point alert e-mail at a staging mailbox; do not run the scanner against production data; do not change production cron; make no production request at all; and keep the RC2 build available for rollback.

Exact steps, in order:

0. With the staging PHP 8.2.36 binary (the same handler cron uses): run `php -l` on each of the 10 PHP files, then run the RC3 tests there if the test bundle can be unpacked on staging.

1. Deploy the RC3 archive to staging with its own `config.php` (see "Staging configuration" below), and confirm `update.php?kind=check` shows `data_exposure`, `push` and `daily_integrity_quarantined`.
2. **HTTP data-folder test (mandatory):** request `…/data/levels.json`, `…/data/audit_*.json` and `…/data/.htaccess` by URL and confirm 403/404 for all, or move the data folder outside the web root.
3. **Client address:** from two different networks, confirm failed attempts are counted per real client. If the host sits behind a proxy, set `ND_TRUSTED_PROXIES` and re-check that a forged `X-Forwarded-For` does not change the bucket.
4. **Token path:** run the real scheduled task with the header token, and confirm a wrong token gives 403 and a 6th wrong token gives 429, then recovers after 15 min.
5. **update.php contract:** send one all-bad, one mixed and one good plan, and confirm 422, 207 and 200 with the expected `rejected` reasons.
6. **Daily upload:** check the daily push and the daily-history diagnostics after one real upload. Confirm the shrink refusal and that no `critical_integrity_failure` appears.
7. **Scanner (one supervised run on staging):** confirm no legacy manage alert, a correct zone-touch wording, and one provisional bar appended only after the close-time ShareSansar confirmation, replaced cleanly by the next official upload. Confirm real-position stop and target alerts still arrive once.
8. **Push isolation:** confirm staging has `ND_PUSH_DISABLE=true` or its own subject, and that no production `vapid.json` or `push_subs.json` was copied.
9. Sign-in checks: change a password and confirm the other devices are signed out.

### Staging configuration (F12 / F1 / F11)

A staging `config.php` must be its own file and must never be a copy of production:
- its own `NEPSE_SECRET`, `NEPSE_TOKEN`, `NEPSE_SETUP` and `ALERT_EMAIL`/`ALERT_FROM`;
- `define('ND_PUSH_DISABLE', true);` (or its own `NEPSE_PUSH_SUBJECT`);
- `ND_TRUSTED_PROXIES` for staging's own proxy, if any;
- never `ND_TEST_FAULTS` (that constant exists only in the test sandbox config);
- no production `vapid.json`, `push_subs.json`, `users.json` or `sessions.json` in the data folder.

## 7. Recommendation: STAGING GO (staging only), conditional on the PHP 8.2.36 lint

All four release blockers, the two round 3 issues and the staging notification isolation are resolved in this build. **Staging must be installed with both `ND_PUSH_DISABLE` and `ND_MAIL_DISABLE` set to true (section 0b).** The one thing not done that was requested is the PHP 8.2.36 lint (binary unavailable here); it is the first staging step and a failure there is a NO-GO.

**Reasons for GO:** every confirmed defect is fixed or has its limit stated; the full regression is green on the final tree (1,581 passed, 0 failed, 29 of 29 mutants killed); the SMC strategy and mandatory engine gates are unchanged; the archive matches its manifest; and the RC2 archive is intact for rollback.

**Reasons production is NO-GO:** nothing ran on PHP 8.2.36 or on the real host; F11 protection and F1 client addresses can only be proven there; the push subject and calendar holiday list need your confirmation; and the supervised scanner run and real token callers haven't been exercised. Production waits for steps 0 to 9 above to pass.

## 8. Deliverables

`nepse-combined-rc3-20261201-iso1.tar.gz` and `.sha256`, `rc3-iso1-MANIFEST.txt` (also inside the archive with `SHA256SUMS`), `rc3-iso1-test-bundle.tar.gz` (all suites, now including `tests/rc3/mutate.py` and `tests/app/cases/rc3_completed.php`; evidence images, `__pycache__`, logs and configs excluded; run with `tests/rc3/regression_all.sh`), `rc2-vs-rc3-iso1.diff`, `rc3-prev-vs-iso1.diff`, `rc3-iso1-regression-summary.txt` and this report. The original RC2 archive and hash are untouched.
