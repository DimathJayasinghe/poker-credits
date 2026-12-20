# Product audit, Stage 1 (read-only)

Date: 2026-12-19. Branch: `improve/ux-audit` (cut from `main` at `728066e`; no code changed, nothing committed; this file is the only change and is uncommitted). Version audited: 1.6.0 (`app/pubspec.yaml` 1.6.0+13).

Goal of the audit: find what stands between today's app and "the best chip-and-pot tracker for in-person Texas Hold'em, with a polished solo mode, ready for store release", without touching the product promises (no real money, no accounts, no analytics, nothing leaves the local network, no dark patterns).

## 0. How this audit was done, and its limits

Read: `CLAUDE.md`, `AGENTS.md`, `docs/STATUS.md` (current blocks; the older phase history from line 225 on only skimmed), `docs/RELEASE_CHECKLIST.md`, `docs/SECURITY_AUDIT_2026-11-08.md`, `PRIVACY.md`, `README.md`, plus the code named in each finding.

Run: `cargo test --workspace --no-fail-fast` (495 passed, 0 failed, 0 ignored) and `fvm flutter test` in `app/` (1306 passed, 29 skipped, 0 failed). `git status` was identical before and after (only the three untracked folders that were already there).

Looked at: 8 golden images (home, player turn, raise sheet, host table, solo table, virtual showdown, solo result, four-colour deck) out of about 70 real goldens (the 141 PNGs under `app/test` also include test-failure artifacts, see K-05). Goldens are rendered by widget tests with fixture data. They show layout, not a running game, and I cite them as "golden", never as "device".

**Emulator pass (done, small).** I installed the existing 1.6.0 release x86_64 APK (`app/build/app/outputs/flutter-apk/app-x86_64-release.apk`, versionName 1.6.0, versionCode 4013, targetSdk 36) on the `Medium_Phone` AVD (1080x2400) after an uninstall, and drove it with `adb input` and screen captures: fresh install through Terms, Intro, Name, Home, Play alone setup, and two hands against 4 bots (Normal, Standard). Captures are in the session scratchpad (`.../scratchpad/emu/01_splash.png` to `12_after_fold.png`, resized to 360 px wide) and cited below as "emulator". It is a release build on an x86 emulator driven by me, so:

- Tap and screen counts are exact. Wall-clock timings come from capture timestamps and carry my tool latency, so I quote bot pacing (seconds between visible actions) but not a "time to first hand" stopwatch figure.
- It cannot answer anything about a real radio, a locked screen, battery, low-end hardware or camera scanning. TalkBack is not installed on this AVD (only Switch Access, Voice Access and the accessibility menu), so X-03 stays unverified.
- Not covered: hosting with a second device, joining, the host showdown sheet, rebuy and seat flows.

Policy pages: Google Play and Microsoft Store pages were fetched on 2026-12-19. What each page did and did not say is recorded in K-01 to K-03. Where a fetch returned only a summary, the finding says so.

### Stage 2 progress (2026-12-20, uncommitted)

Done (committed on `improve/ux-audit`, not pushed): pot oracle and wider engine fuzz (E-01 part), WINS tag in ink (V-02), haptic cues (A-02), Home caption (O-02), the turn block easing (A-01 start), 48 px tap floor (X-01 part). Pipeline rehearsed on GitHub in draft PR #19; cargo deny fixed in PR #20. Earlier: the client-side fold guard (E-03: two taps when checking is free, one when facing a bet; the optional take-back is not built); privacy statements aligned with the published Data safety form (K-02, text part only); the Name-step trap (O-01: solo falls back to "Player", plain error); the release workflow and its checklist section (section 6b, ADR-023, `docs/RELEASE_CHECKLIST.md` 3b). Not started: R1 to R4, R6 beyond the trap, R7 to R12. Still needed from you: the `store-release` environment, the five secrets and Play API access (none exist yet; checked with `gh`), a physical-phone check of SCAN QR CODE (J-01), and the decision on replacing the scanner if traffic proves it sends diagnostics. Details: `docs/STATUS.md`, top block.

### Owner decisions since the first report (2026-12-19)

- Keep the first-run Name step (the trap in O-01 gets fixed, the step stays).
- No iOS for now; the README and store text should say Android, Windows and Linux (K-04).
- Sign the GitHub APKs with the upload key, and move releases to CI/CD (section 6b).
- The scope of the audit also covers micro-animations, reactions, effects, colours, smoothness, missing features and game mechanics (sections 4.12 to 4.14).
- Capture the scanner traffic: tried, inconclusive (K-02, J-01). Read the Play listing in Chrome: done (K-02, K-06).
- Sound clips not yet auditioned. I cannot listen to audio, only measure it; the author's analyser already reports 0 problems (STATUS), so the audition stays with you (`xdg-open tool/sounds/audition.html`).

## 1. Project map

- **Layout.** Cargo workspace: `crates/poker_engine` (pure, deterministic rules; 17 source files, 14 test files), `crates/poker_bots` (bot AI), `crates/poker_server_core` (room actor, WebSocket/TLS server, journal; 31 files), `server/` (standalone binary), `packages/poker_bridge/rust` (flutter_rust_bridge glue). Dart: `app/` (about 18,500 lines in `lib`, 12,400 in `test`), `packages/poker_protocol` (wire models), `packages/poker_bridge`. Rust is about 14,900 lines of source and 15,000 of tests.
- **State management.** `refena_flutter` providers under `app/lib/provider/` (connection, host, join, solo, settings, services). The server's `ROOM_STATE` view is the single source of truth; `app/lib/model/room_state.dart` only mirrors it. `app/lib/model/runout_pacer.dart` paces what is shown, not what is decided.
- **Bridge.** The app starts the Rust server in-process through FRB. The host's own UI talks to it over loopback (`wss://127.0.0.1` pinned, `ws://127.0.0.1` for solo); guests connect over the LAN with TLS 1.3 pinned to the host's certificate (ADR-019).
- **Flows.** Host: `host_page` to lobby with QR on `table_page` (also the seated host's `player` view). Join: `join_page` (room code, QR scan via `scan_page`, typed address, "Games on this Wi-Fi" list). Solo: `solo_setup_page` to `solo_table_page` (reuses `player_page` with `solo: true`) to `solo_result_page`.
- **Where chip state lives.** Only in `poker_engine::GameState` inside the room actor. Dart holds no poker rules (also checked: the action buttons are built from `TURN_PROMPT.legal`, `action_buttons.dart:7-8`).
- **Reconnect and rejoin.** Session token stored in the platform secure store; `RESUME` on reconnect; client backoff 0.5 s to 10 s with 20% jitter (`app/lib/net/backoff.dart`); `AppLifecycleState.resumed` triggers `reconnect()` (`player_page.dart:97-103`); server journal plus snapshot restore a crashed host (`docs/RESILIENCE_AND_CRASH_HANDLING.md`, replay property test).
- **Tests and CI.** `ci.yml`: Rust fmt, clippy `-D warnings`, `check_no_state_logging`, `cargo test --workspace`; Dart format, analyze, app, protocol and bridge tests, `check_web_safe`, MSIX manifest check, web build smoke test; `cargo deny`. `desktop-builds.yml` (manual): Windows and Linux bundles, installer, MSIX. 22 E2E scenarios against the real server, skipped unless `POKER_BRIDGE_LIB` is set.
- **Release targets.** Android on Google Play (1.6.0, version code 13) and as a debug-signed APK on GitHub; Windows on the Microsoft Store (product 9P9FSHQD11V3) plus installer and zip; Linux tarball. **iOS and macOS have never been built from this repository** (`docs/RELEASE_CHECKLIST.md` section 4). An unsigned iOS sideload workflow exists only on the unmerged branch `build/ios-sideload` (commit `65a273f`, adds `.github/workflows/ios-unsigned.yml`); I have not seen it run.

## 2. What exists versus `docs/STATUS.md`

STATUS (last updated 2026-12-02) matches the code and the test runs on every point I checked: engine, TLS, virtual cards, solo with bots, sound, privacy policy, 18+ Terms, store kits, no-scroll layouts, 495 Rust and 1306 app tests.

Differences and partly built things:

| Item | STATUS says | Reality found |
| :--- | :--- | :--- |
| iOS | Never built | A CI workflow to build it unsigned exists on `build/ios-sideload` (not merged, not mentioned in STATUS). Output unseen. |
| `AGENTS.md` | n/a | Stale copy of `CLAUDE.md`: no model-strategy or Store rows, says graphify "not built yet" although `graphify-out/graph.json` exists, names "Codex" in the attribution rule. |
| Privacy policy location | n/a | Task brief names `docs/PRIVACY`; the file is `PRIVACY.md` in the repo root. |
| Test-artifact PNGs | "tracked by mistake, consider `git rm --cached`" | Still tracked: 68 files under `app/test/pages/failures/`; `.gitignore` has no rule for them. |
| Old STATUS blocks | Say the Guide tab is "specified but not built" | The Guide tab is built (golden `tab_guide_*`). STATUS marks these blocks as history; still confusing. |
| README | "Flutter for Android, iOS, Windows, macOS and Linux" | True of the code, not of the shipped builds (see iOS above). |
| Partly built | Odd-chip rule | Implemented and tested in the engine, never shown to players (E-02). |
| Partly built | Bot reads and ranges | Shipped, with weak training evidence (S-03). |
| Not built, by decision | Settlement and cash features, localisation, mDNS discovery, private-game switch for the lobby list | Unchanged. |

## 3. What is already strong (so the roadmap does not redo it)

- **Chip conservation.** `poker_engine/tests/properties.rs` fuzzes folds, checks, calls, raises (including values past `MAX_CHIPS`), timeouts, starts, showdown begin and resolve, undo, pause, resume, rebuy, sit-out, remove, leave and seat moves over 2 to 6 players with 1 to 120 steps, asserts conservation after every command (adjusting for rebuys and cash-outs), checks that rejected commands never mutate state, round-trips through JSON mid-run and replays exactly. `replay_property.rs` repeats this at room level with kicks, top-ups and snapshots at arbitrary points. A past soak at 50,000 cases found a real bug that is now a named regression test (`properties.rs:382`).
- **Double taps.** Every `GAME_ACTION` carries `action_seq`, a per-session counter from the server (`protocol.rs:164-169`, `ops.rs`), so a repeated CALL is not applied twice.
- **No poker rules in Dart.** Buttons exist only if the server offered them.
- **Colour is tokenised.** All 29 lines with a colour literal sit in `theme/tokens.dart`; none anywhere else in `app/lib` (`grep "Color(0x"`). 310 uses of the spacing tokens in pages and widgets.
- **Contrast passes.** Computed from `tokens.dart`: ink on paper 14.9:1, muted on paper 5.9:1 (light) and 7.2:1 (dark), accent text on paper 5.0:1, on-accent 5.8:1 (light) and 6.1:1 (dark), suits on card face 7.4 to 9.4:1 (red 7.5, green 7.4, blue 9.4). These are flat-colour calculations: `tokens.dart` itself warns that small text in the accent colour can fall under 4.5:1 once the paper grain is laid over it, so accent is used for fills and large type only, and nothing here was measured on a rendered screen. A four-colour deck exists (Settings, `fourColourDeck`).
- **Reduce motion** is honoured by the OS flag in the pacer, splash, title echo and opponent strip (`disableAnimations`).
- **Battery design.** The room actor sleeps until its next deadline (`actor.rs:325`, `sleep_until`) rather than ticking; wake lock is a Settings switch (default on).
- **Hardening.** TLS 1.3 pin, per-IP failed-join limiter, 4-character codes drawn from a 32-letter alphabet without look-alikes (1,048,576 codes), HTTP rate limits, hostile-input fuzz test, secrecy tests for virtual cards (`cards_leak.rs`, `cards_secrecy.rs`), `allowBackup=false`, cleartext off.

## 4. Findings

Priority: Critical (blocks release or breaks a promise), High, Medium, Low. Effort: S (under a day), M (1 to 4 days), L (more). "Unverified" means the cause is plausible from code but needs a device to confirm.

### 4.1 Correctness and trust

#### E-01. Pot correctness has no independent oracle; blind changes are not fuzzed; the room chip check is a loose ceiling
- **Problem.** The fuzz proves chips are conserved and replays are exact. It does not prove the chips went to the right people. In the engine fuzz, showdown allocations come from a random byte (`Step::Resolve(u8)`, `properties.rs:141`), so conservation holds by construction. The engine generator never issues `Configure` (blinds changing) or a mid-run `AddPlayer` (`properties.rs:28-46`; both appear only in hand-written tests such as `blinds.rs:122`), although `machine.rs:65-69` shows both clear the undo history. The room-level generator (`replay_property.rs`) does cover mid-session joins, rebuys, kicks, seat moves, sit-outs, leaves and timeouts, but not blind changes, and its chip check is a loose ceiling: `on_table + ledger <= 500 * 7 + 100 * 200` (about lines 239-246), so a loss or gain of a few chips would still pass.
- **Evidence.** `crates/poker_engine/tests/properties.rs:28-46,141,184-222`; `crates/poker_engine/tests/pots.rs` (4 hand-picked contribution sets, `pots.rs:115`); the 50,000-case soak bug at `properties.rs:382`. Default case count is 300 (`properties.rs:225`), and 64 for the room replay test (`replay_property.rs:250`); CI runs the defaults.
- **Recommendation.** (1) Add a reference implementation of side-pot construction and winner selection (a slow, obviously correct version) and compare it to the engine for random contributions, folds and hand strengths. (2) Add `Configure` to both generators and `AddPlayer` to the engine generator. (3) Add a scheduled CI job with `PROPTEST_CASES=20000`. (4) Replace the room-level ceiling with an equality asserted after every op in `replay_property.rs`: chips on the table plus the ledger of cashed-out players equals the buy-ins of everyone who ever sat plus approved rebuys.
- **User impact.** A wrong pot split is the one bug that destroys trust in a chip tracker. Today the engine is very likely right (495 tests, one soak), but the evidence is indirect.
- **Priority.** High. **Effort.** M.
- **Dependencies.** None. **Acceptance.** The oracle test passes on 10,000 random hands; a deliberately broken side-pot builder (mutation) makes it fail; the nightly soak runs green for a week.

#### E-02. The odd-chip rule is invisible to players
- **Problem.** README promises odd chips; the engine implements "first winner clockwise from the button gets it". Nothing in the app explains it. A player who sees "+61" next to "+60" has no way to know why.
- **Evidence.** `grep -i odd` finds nothing in `app/lib/util/guide_content.dart`, `strings.dart` or `widget/table/pot_results.dart`. Golden `table_virtual_showdown_phone_portrait` shows the result line "MAIN POT 180: Alice +180" with no rule note. Engine side: `crates/poker_engine/src/pots.rs:114-143`; tests in `crates/poker_engine/tests/` (`machine.rs:283`, `showdown.rs:107`, `deal.rs:227`).
- **Recommendation.** Add one line to the pot result when a split leaves a remainder ("1 odd chip to Bob, first left of the button"), and a short Guide paragraph. Keep the rule in Rust: have the server mark which share received the odd chip (additive optional field on the pot result) rather than deriving it in Dart.
- **User impact.** Removes the most common "is this app cheating me?" moment at a real table, and answers the question the host gets asked.
- **Priority.** Medium. **Effort.** S.
- **Dependencies.** Additive wire field, see roadmap R3. **Acceptance.** A split with a remainder shows the odd-chip line on host, guest and solo screens; a split with none shows nothing extra; a v1 fixture without the field still parses.

#### E-03. FOLD has no guard, sits next to CALL and CHECK, and the player cannot take it back
- **Problem.** One tap sends `FoldAction` immediately (`player_page.dart:583`). FOLD is a half-width button next to CALL or CHECK with a 16 px gap (`action_buttons.dart:100-110`), at the same height. When checking is free the button is still offered: the engine returns `can_fold: true` unconditionally (`crates/poker_engine/src/validator.rs:89`), so the guard has to live in the app. Only the host can undo, and only after the fact.
- **Evidence.** Golden `player_turn_phone_portrait` (FOLD and CALL 20 side by side, TOP UP / SIT OUT / LEAVE directly below at the same weight). Leave has a confirm (`player_page.dart:157`); fold does not.
- **Recommendation.** First, client only: when CHECK is legal, FOLD needs a deliberate gesture (press and hold, or a confirm chip) and is visually quieter; keep one-tap fold when facing a bet. Second, optional and needing your approval: a short "take back" window (about 2 seconds) for the player's own last action, implemented as a server rule, since only the server may rewind.
- **User impact.** Folding a free check by accident is the classic mobile-poker rage moment; here it also needs a host to untangle it at the table.
- **Priority.** High. **Effort.** S for the client guard; M for take-back.
- **Dependencies.** Take-back changes protocol behaviour (see section 6). **Acceptance.** With CHECK legal, a single tap on FOLD does nothing and a hold or confirm folds; facing a bet, one tap folds as before; widget tests for both; take-back (if approved) rewinds only that player's last action, only within the window, and never after another player has acted.

#### E-04. Undo is generous but silently disappears after seat, rebuy or blind changes
- **Problem.** Undo reaches back 5 steps (`undo.rs:9`) and crosses a payout and a deal in real-card rooms (`history_effect` records `StartHand`, `BeginShowdown`, `ResolveShowdown`). But `AddPlayer`, `MoveSeat`, `RemovePlayer`, `Rebuy` and `Configure` clear the history (`machine.rs:65-69`). A host who approves a top-up and then notices an earlier mis-tap finds Undo gone with no explanation. In virtual-card rooms undo stops at the betting round (`strings.dart:327`).
- **Evidence.** `crates/poker_engine/src/machine.rs:57-74`; `app/lib/util/strings.dart:327-328`; host golden `table_betting_phone_portrait` (UNDO shows no depth or state).
- **Recommendation.** Show Undo's depth ("Undo: 3 steps") and disable it with a reason ("Seats changed; Undo starts again") instead of failing silently. Do not change engine behaviour.
- **User impact.** The correction tool is trusted only if the host can predict it.
- **Priority.** Medium. **Effort.** S. **Dependencies.** The depth needs to reach the client: additive field in the room view. **Acceptance.** After a top-up the button shows the reason; after a fold it shows the step count; no wire break for older clients.

### 4.2 First-run and first-hand experience

#### O-01. Four gated screens before Home; "Skip for now" on the Name step leaves an empty name that blocks Start
- **Problem.** `LaunchGate` shows splash (1.6 s, 0.8 s on later runs, `services.dart:51`), Terms (agree switch plus Accept), Intro (tour / lesson / skip) and a Name step before Home (`launch_gate.dart:73-84`). The Solo setup and Host forms already have a name field prefilled from that step (`solo_setup_page.dart:104`). Measured on the emulator (fresh install): splash, Terms (switch tap, Accept), Intro (Skip), Name (Skip for now), Home, "Play alone", setup, Start. That is 5 taps to reach the setup form. The Name step's "Skip for now" is a trap: the setup form then shows an empty name, and tapping START GAME gives a red bar reading "USE 1 TO 20 LETTERS, DIGITS, SPACES, - OR _" (emulator `07_start_empty_name.png`), which reads like a rule, not "please enter a name". With that fixed (tap the field, type, dismiss the keyboard, Start) the run was 9 taps plus typing from launch, and the first hand was dealt and the first prompt shown about 6 s after Start (emulator `08` to `09`).
- **Evidence.** `launch_gate.dart:73-84`, `services.dart:51`; emulator `02_terms`, `03_intro`, `04_name`, `06_solo_setup`, `07_start_empty_name`; STATUS "First-run name step" block (it was added at the owner's request). On the Intro screen the red primary action is the 2-minute tour; "Skip, I know my way" is the third row (`03_intro`).
- **Recommendation.** Owner decision 2026-12-19: keep the Name step. Fix its trap instead: "Skip for now" should store a default name ("Player") so the setup forms are never empty, and the empty-name error should use plain words ("Type a name to sit down"). Keep Terms (18+ is a store requirement). Optionally fold Intro into one Home card ("New here? 2-minute lesson") rather than a gate, and make "Play alone" the prominent first-run action.
- **User impact.** Cuts the time to the first hand, and the first impression is the table, not a form.
- **Priority.** Medium. **Effort.** S. **Dependencies.** None now that the Name step stays. **Acceptance.** Skipping the Name step never leaves an empty name or a cryptic error on any form; a fresh install reaches a dealt solo hand in at most 4 taps after Terms with no typing; existing installs are migrated without seeing any step again; `launch_gate_test` updated.

#### O-02. Home does not say "play chips, no money, 18+"
- **Problem.** The tagline reads "Chips and pots, with real or in-app cards." The three actions are clear (golden `tab_play_phone_light`), but nowhere on Home does it say the chips are only counters. That is in the Terms and Guide, which are one-time reads.
- **Evidence.** Golden `tab_play_phone_light`; `strings.dart` tagline.
- **Recommendation.** One quiet caption line under the tagline or in the footer cell: "Play chips only. No real money. 18+." It also reads as the in-app disclosure store reviewers like to see.
- **User impact.** Clarity for new users and a consistent message across listing, Terms and app.
- **Priority.** Low. **Effort.** S. **Dependencies.** Height budget on small phones (no-scroll rule; the caption drops first). **Acceptance.** Visible at 390x844, hidden before anything else shrinks at 320x568; golden regenerated.

#### J-01. "Scan QR code" did nothing in four tries on the emulator (unverified, never run on any device)
- **Problem.** On the Join page the black SCAN QR CODE button is the primary join path and the safest one (the QR carries the host's certificate pin). Tapped four times over about 3 minutes, it never opened the scanner: the screen stayed on Join, and each tap made the app log `[HostFinder] browsing 252 addresses for open games` again (a restart of the nearby search). `_scan` in `join_page.dart:121` only pushes `ScanPage`, and `ScanPage` does not pop on a camera error, so the cause is not visible from code. Camera permission was granted, the AVD has `hw.camera.back=virtualscene`, and the same build navigated everywhere else.
- **Evidence.** Emulator `22_join_page.png` to `26_scan_tap.png`; logcat of the app pid; `join_page.dart:121,376-382`; `docs/RELEASE_CHECKLIST.md` section 2 lists the camera scan as never tested on a phone.
- **Recommendation.** Reproduce on a physical phone first (it may be emulator-specific). If it reproduces, add a widget test that taps the button and expects `ScanPage`, and log the push and the camera start.
- **User impact.** If real, the recommended way to join does not work, and guests fall back to the weaker code path.
- **Priority.** High until reproduced or cleared. **Effort.** S to reproduce, S to M to fix. **Dependencies.** A phone. **Acceptance.** On a phone, tapping SCAN QR CODE opens the camera view within a second and a host QR joins the game.

### 4.3 Host experience

#### H-01. Anyone with the room code (or on the lobby list) can take a seat; no approve, lock or unlisted option
- **Problem.** Joining is automatic until seats run out (`ops.rs`, `seat_player` at about line 389). The host can kick afterwards (`HostCommand::Kick`). Rooms still in the lobby are published to everyone on the Wi-Fi at `GET /v1/lobbies`. README already tells players to use a trusted network, but the app does not give the host a control.
- **Evidence.** `ops.rs:389-418,713-715`; `registry.rs:140`; README line 118; STATUS lists the "private-game switch for the lobby list" as not done.
- **Recommendation.** Two host switches in setup: "List this table on the Wi-Fi" (default on) and "Lock table when the first hand starts" (default on), plus an "approve new players" toggle for shared networks.
- **User impact.** Stops a stranger on dorm or café Wi-Fi from sitting at the table or seeing it. Also a privacy-promise reinforcement.
- **Priority.** Medium. **Effort.** M.
- **Dependencies.** New optional `RoomConfig` fields (additive, serde default); compat plan in section 6. **Acceptance.** A locked or unlisted room refuses or hides as set; an older guest can still join an unlocked room; fixtures updated.

#### H-02. Late joiners always get the starting stack
- **Problem.** `seat_player` gives every new player `config.starting_chips`, even after blinds have risen or the table has moved on. There is no per-player buy-in the host can set, so a late joiner at a 6-hour tournament table gets either too much or needs hand-made top-ups.
- **Evidence.** `ops.rs:389-396`; top-ups are host-approved amounts (`ops.rs:868`).
- **Recommendation.** Let the host set the buy-in when approving a mid-session join (default: starting stack), and show it in the join notification.
- **User impact.** Real home games have late arrivals; today's workaround is a top-up conversation.
- **Priority.** Medium. **Effort.** M. **Dependencies.** Same compat plan as H-01. **Acceptance.** A late join shows the host an amount to confirm; chip totals still reconcile in the E-01 invariant.

### 4.4 Player-phone experience

#### P-01. The raise sheet has MIN and ALL-IN but no pot-size presets
- **Problem.** Golden `player_raise_phone_portrait`: minus, a large number, plus, a slider, MIN, ALL-IN, and a confirm. Players think in "half pot", "pot".
- **Evidence.** Golden `player_raise_phone_portrait`; `widget/player/raise_slider.dart`.
- **Recommendation.** Add chips for 1/2 pot, 3/4 pot and pot, clamped to the server's min and max. Compute them in Rust and send them with `TURN_PROMPT` (additive), so Dart does no poker arithmetic beyond display.
- **User impact.** One tap to a normal bet; fewer fat-finger slider drags.
- **Priority.** Medium. **Effort.** S to M. **Dependencies.** Additive `TURN_PROMPT` field. **Acceptance.** Each preset lands on a legal amount or is hidden; a fixture exists for the new field.

#### P-02. The turn alert only works while the app is in front (unverified on device)
- **Problem.** `Sound.play` returns when the app is not in front (`sound.dart`, the `foreground` gate); the vibration and sound cue are fired from the pages themselves (`player_page.dart:250-251`, `table_page.dart:188-189`), which only run while the page is showing; `POST_NOTIFICATIONS` is declared for the host's foreground service, and no guest notification was found. A guest whose screen locks between turns hears and feels nothing. The mitigation is `keepAwake` (default on).
- **Evidence.** `sound.dart`, `haptics.dart`, `app_settings.dart:63`, `AndroidManifest.xml:3-18`.
- **Recommendation.** First verify on two phones with auto-lock set to 30 s. If confirmed, either keep the wake lock while a player is seated (not only as a setting) or add a "your turn" local notification for the time the app is backgrounded but connected.
- **User impact.** The most common failure at a real table is "waiting for you, ...".
- **Priority.** Medium. **Effort.** S (measure) then M. **Dependencies.** Notification use must be disclosed in the Data safety answers and `PRIVACY.md`. **Acceptance.** A 30 s-auto-lock phone still gets a cue within 1 s of its turn, or the app visibly explains what it will not do.

### 4.5 Solo mode

#### S-01. No game-speed control; pacing is fixed in server and client
- **Problem.** Bots think 0.7 to 11 s by situation (STATUS), the all-in run-out waits 1.6 s per street (`config.rs:137`), cards flip in 460 ms with 260 ms gaps (`tokens.dart` `flip`, `dealGap`). The server already has `bot_think_scale` (`config.rs:133`, default 1.0) and the client has instant mode, but neither is reachable from Settings. The OS reduce-motion flag skips client animation only (`table_page.dart:298`, `player_page.dart:384`); server waits are unaffected.
- **Evidence.** `config.rs:110-137`, `bots.rs:302-304`, `tokens.dart`. Emulator (`11_after_call.png`, 4 captures): after my call the visible actions came at t+1.3 s (Zoe's turn), 4.7 s (flop dealt, Freya folds), 7.4 s (Felix bets 170) and 10.0 s (Lena calls, my turn), about 2.5 to 3 s per bot action. After I folded, the rest of the hand (an all-in and a fold) and the result took about 13 s before the next hand's first prompt (`12_after_fold.png`), with no way to skip while folded.
- **Recommendation.** A "Game speed" choice in Solo setup and Settings: Relaxed (today), Quick (about half), Instant (no think time, no run-out delay). Reduce-motion defaults to Quick. Whatever the setting, once the human has folded, play the rest of the hand at Quick or faster.
- **User impact.** Experienced players and repeat sessions stop waiting on animations; this is the single biggest solo complaint risk.
- **Priority.** Medium. **Effort.** M. **Dependencies.** Additive field in the solo part of `RoomConfig`; solo talks only to its own local server, so version skew is not a risk. **Acceptance.** At Instant, a 6-player hand completes in under 5 s; at Relaxed behaviour is byte-identical to today (replay test).

#### S-02. Bot actions are shown for one beat only, and the plates carry little
- **Problem.** A one-line ticker under the pot names only the latest action ("> FELIX BETS 170", "> DEE FOLDS", "> LENA CALLS 70"); the previous one is gone within seconds. The bot plates show name, stack, two card backs and, after folding, FOLDED; they do not show what that bot has put in this street, so the only trace of Felix's 170 is his stack dropping from 1430 to 1260. Opponent text is 11 px (`opponent_strip.dart:174`), below the 12 px caption token.
- **Evidence.** Emulator `09_dealt.png`, `11_after_call.png`, `12_after_fold.png`; `opponent_strip.dart:150-174`; golden `solo_table_five_phone_dark` (same plate content); the host table plate does show `BET 60` (golden `table_betting_phone_portrait`), so the data exists.
- **Recommendation.** Show each bot's bet for the street on its plate (as the host table does) and keep its last action ("RAISED", "CALLED") until the street ends, in at least 12 px; keep the ticker for the newest action.
- **User impact.** Solo poker is read-the-table; with one fleeting line the bots feel arbitrary and the player cannot review what just happened.
- **Priority.** Medium. **Effort.** S. **Dependencies.** None (the view already carries per-seat bets). **Acceptance.** With 5 bots, every bot's bet this street and last action are readable at arm's length until the next street; no new 11 px text.

#### S-03. Bot difficulty is judged on weak evidence
- **Problem.** STATUS says so itself: Normal -7.6 +- 18 bb/100 and Hard +45.7 +- 22 bb/100 versus BASE, final vectors not re-validated with `train eval`, "Easy loses to sensible play", and the Normal/Hard gap does not show against scripted humans. A tester may find Normal and Hard feel the same.
- **Evidence.** `docs/STATUS.md` bot block (lines 21-29).
- **Recommendation.** Re-run `train eval` on fresh seeds and record the table in `docs/GAME_LOGIC_AND_RULES.md`; add a CI-sized test that Hard beats Easy over N hands at a stated confidence; then run a short owner playtest with the three levels in a row.
- **User impact.** "Hard feels hard" is the core solo promise.
- **Priority.** Medium. **Effort.** M. **Dependencies.** None. **Acceptance.** Published ordering Easy < Normal < Hard with intervals that do not overlap, or the levels are retuned until they do.

#### S-04. Your cards start face down every hand, even when playing alone
- **Problem.** Each hand shows "TAP TO SHOW YOUR CARDS" over two card backs, and the Settings switch "cards face up" defaults off (`app_settings.dart:65`). On a table of friends that is right; alone on a phone it adds a tap per hand.
- **Evidence.** Emulator `09_dealt.png`; `app_settings.dart:65`; `settings_page.dart:167`.
- **Recommendation.** Offer "Show my cards automatically" as a choice on the solo setup form (default on there), keeping the global default for tables.
- **User impact.** Faster solo hands; no effect on shared tables.
- **Priority.** Low. **Effort.** S. **Dependencies.** None. **Acceptance.** A solo game with the choice on deals face-up; hosted games behave as today.

### 4.6 Visual design

#### V-01. Tokens are used for colour but only partly for type and spacing
- **Problem.** 129 `fontSize:` literals in `pages/` and `widget/` against 17 uses of `BrutalType`; 21 numeric `EdgeInsets` literals; spacing tokens are used (310 uses). The scale has `headline 34, section 26, body 14, caption 12` and nothing for the dense game plates, so each plate invents its size (the 11 px in S-02 is one).
- **Evidence.** `tokens.dart` `BrutalType`; counts by `grep` in `app/lib/pages` and `app/lib/widget` (top files: `showdown_panel.dart` 9, `table_page.dart` 8, `seat_plate.dart` 6, `join_page.dart` 6).
- **Recommendation.** Add `BrutalType.plate` (12) and `BrutalType.numeral` tokens, replace literals in game widgets, and let `tool/check_web_safe.sh` (which already guards colour) also flag new `fontSize:` literals outside `theme/`.
- **User impact.** Consistent hierarchy; less drift as features land.
- **Priority.** Medium. **Effort.** M. **Dependencies.** Goldens will move; review them once. **Acceptance.** No `fontSize:` literal outside `theme/` and the documented display pieces; guard in CI.

#### V-02. Win, turn, all-in and danger share one red
- **Problem.** `signal`, `danger` and `info` are aliases of `accent` and `ink` (`tokens.dart`, the getters marked "old call sites keep working"). In the goldens, YOUR TURN, RAISE, WINS, ALL-IN and the acting seat are all the same vermilion; meaning rides on label and position (a deliberate rule from ADR-015). That is colour-blind safe, but "WINS" and "ALL-IN" being the same tag colour slows scanning.
- **Evidence.** `tokens.dart`; goldens `table_virtual_showdown_phone_portrait` (red WINS tag), `table_betting_phone_portrait` (red ALL-IN, red acting seat).
- **Recommendation.** See the visual direction in section 5: WINS becomes an ink-filled tag (14.9:1), red stays for turn and danger. No new hue (red and green have equal luminance here, 1.03:1, so a green would fail for colour-blind players).
- **User impact.** Quicker reading of who won versus who is on the clock.
- **Priority.** Low. **Effort.** S. **Dependencies.** Goldens. **Acceptance.** WINS and ALL-IN differ in fill and luminance in both themes.

### 4.7 Audio and animation

#### M-01. One sound switch; clips were never heard by the author; foreground only
- **Problem.** 21 synthesised clips (`app/assets/sounds`, `tool/sounds/make_sounds.py`) behind one on/off switch; volume is the phone's. STATUS: "I could not listen to them: only measured them. The owner must audition the set." Whether you did is not recorded. Haptics have a separate switch. There is no way to keep the turn cue and drop the rest, which matters on a table with several phones in a quiet room.
- **Evidence.** `sound.dart:8-10`, STATUS sound block, `settings_page.dart:142-148`.
- **Recommendation.** Confirm the audition; then split the switch into "Your turn alert" and "Table sounds". No volume slider (platform volume is the right control).
- **User impact.** Five phones chiming at once is the first thing a host will mute.
- **Priority.** Medium. **Effort.** S. **Dependencies.** Your audition. **Acceptance.** Each switch independently silences its cues; turn alert still plays with table sounds off.

### 4.8 Accessibility

#### X-01. Touch targets: 44 px is asserted, 48 is the token, game screens are not checked
- **Problem.** `BrutalMetrics.tap = 48`, `tapPlayer = 56`, yet the test asserts 44 x 44 and only on non-game screens (`screens_layout_test.dart:139-149`). I found no equivalent size assertion for seat plates, the opponent strip or the top-bar cells on the game screens (their sweeps check overflow, not tap size). Android's accessibility guidance uses 48 dp.
- **Evidence.** `tokens.dart` (`tap`, `tapPlayer`), `screens_layout_test.dart:141-149`; `grep` for tap-size checks in `app/test` finds only that file and `brutal_button_test.dart`.
- **Recommendation.** Raise the assertion to 48 and extend it to the game screens; fix what it finds.
- **User impact.** One-handed, fat-finger safety at the table.
- **Priority.** Medium. **Effort.** S. **Dependencies.** None. **Acceptance.** Test passes at 48 on all screens at 390x844 and 844x390.

#### X-02. Game screens cap text scale by height
- **Problem.** `player_page.dart:444-445`, `table_page.dart:240-245` clamp text scale so nothing scrolls (the no-scroll rule). A user at system scale 2.0 gets a smaller scale exactly on the screens where they need it. Non-game screens do not cap (STATUS ruling).
- **Evidence.** The two lines above; `docs/UI_DESIGN.md` section 4b.
- **Recommendation.** Offer a "Large text layout" for game screens (fewer opponents shown, actions only) instead of shrinking text; document the cap in the Guide.
- **User impact.** Low-vision players can use the table.
- **Priority.** Medium. **Effort.** M. **Dependencies.** Needs a design pass. **Acceptance.** At system scale 2.0 the player screen shows at least the pot, own chips and the three action buttons at 2.0.

#### X-03. Screen-reader support exists but its coverage is unverified
- **Problem.** 91 `Semantics` usages across 20 files, cards carry labels (`playing_card.dart:75`), the action ticker is a live region. No evidence that a turn change is announced, or that the host table reads well, and no TalkBack run is recorded.
- **Evidence.** `grep Semantics`; `action_ticker.dart:26`.
- **Recommendation.** A 30-minute TalkBack pass on Home, Join, Player (turn, raise sheet), host table; add a live-region announcement for "Your turn" if missing.
- **User impact.** Blind and low-vision players can play seated games.
- **Priority.** Medium. **Effort.** S to M. **Dependencies.** Device or emulator. **Acceptance.** A recorded TalkBack run completes a hand without sighted help.

### 4.9 Performance and reliability

#### R-01. Battery, low-end phones and Wi-Fi drops are untested on hardware
- **Problem.** The design is sound (event-driven actor, backoff, resume, E2E over real sockets on loopback), but STATUS and the release checklist both say no physical phone was used: no 30-minute hosted battery check, no low-end device, no real Wi-Fi drop. Release APK arm64 is 35.3 MB (STATUS). One data point from the emulator pass: during a solo game the release x86_64 build held a total PSS of about 104 MB (RSS about 223 MB) per `dumpsys meminfo`; an x86 emulator is not a low-end phone, so this says nothing about 2 GB devices.
- **Evidence.** `docs/RELEASE_CHECKLIST.md` section 2; STATUS "Not verified" lines in the 1.4.0 and 1.5.0 blocks.
- **Recommendation.** Run checklist section 2 once on a low-end Android phone (2 to 3 GB RAM) and capture `adb shell dumpsys batterystats` and `dumpsys meminfo` before and after a 30-minute host session.
- **User impact.** A host phone that dies at 2 a.m. ends the game for everyone.
- **Priority.** Medium (unverified). **Effort.** S. **Dependencies.** A phone. **Acceptance.** Drain per 30 minutes and peak memory recorded in `docs/STATUS.md`; a Wi-Fi drop of 20 s resumes without a lost seat.

### 4.10 Security and abuse

#### Z-01. GitHub APKs are signed with the public debug key
- **Problem.** The GitHub release APKs use Android's debug signing key (owner decision, STATUS). Anyone can build an APK that Android accepts as an update to a sideloaded install, if a user can be tricked into installing it. The Play build is re-signed by Google and is not affected.
- **Evidence.** `docs/SECURITY_AUDIT_2026-11-08.md` F3, STATUS 1.5.0 block, README line 54.
- **Recommendation.** Sign GitHub APKs with the upload key (a different key from the one Play uses to sign what users get), or stop publishing APKs on GitHub once Play is live. Your decision.
- **User impact.** Protects sideload users who hold session tokens and a pinned host identity.
- **Priority.** Medium. **Effort.** S. **Dependencies.** Existing sideload users must uninstall once (README already warns). **Acceptance.** `apksigner verify --print-certs` shows the upload key on release APKs.

#### Z-02. Remaining design risks are known and mostly accepted
- **Problem.** Audit R1 (trust on first use for code and lobby joins), R2 (TLS key is a 0600 file), and the open-join question in H-01. The room-code space is 1,048,576; failed joins and HTTP lookups are rate-limited per IP; the reducer rejects a repeated `action_seq` and flags a skipped one as out of sync (`ops.rs`, `op_act`, lines 528-541), and a hostile-input fuzz test (`tests/fuzz.rs`) runs against the server.
- **Evidence.** `docs/SECURITY_AUDIT_2026-11-08.md` residual risks; `room_code.rs`; `config.rs` limits.
- **Recommendation.** Nothing new beyond H-01 and Z-01. Keep the "use the QR code" copy prominent.
- **User impact.** A guest who joins by code on a hostile network pins whatever answers first; the QR path avoids that.
- **Priority.** Low. **Effort.** n/a. **Dependencies.** H-01 for the host-side controls. **Acceptance.** The first-join copy keeps recommending the QR code; any later change to R1 or R2 goes through the security document.

### 4.11 Store readiness

#### K-01. Google Play: current state is compliant; two items to watch
- **Problem.** (a) Target API: Flutter 3.41.9 sets `targetSdkVersion = 36` (`FlutterExtension.kt` in `~/fvm/versions/3.41.9`), and `app/android/app/build.gradle.kts:44` takes it. A Play Help result summary states new apps and updates must target API 36 from 2026-08-31; the Developer Policy page I fetched states only the rolling rule "within one year of the latest major Android version release". A Google blog result mentions API 37 from August 2027; I did not fetch that page. (b) Simulated gambling: in the policy page I fetched, "simulated gambling content" appears only as a condition for showing gambling ads ("App must not provide simulated gambling content (for example, social casino apps; apps with virtual slot machines)"); the page states no age rating or region rule for simulated gambling. STATUS records that Google's notice gave simulated gambling as the reason for blocking Algeria, Iran, South Korea, Libya, Qatar, Syria and Yemen; the policy page I fetched does not state a region rule, so that rule sits in a source I did not read (STATUS says South Korea needs its own GRAC rating). Also from STATUS: Closed testing - Alpha is not synced with Production and still includes Türkiye; remove it there if the track is used again.
- **Evidence.** Fetched pages: Play "Real-Money Gambling, Games, and Contests" (support.google.com/googleplay/android-developer/answer/9877032) and "Google Play's Target API Level Policy" (answer/16561298), 2026-12-19; no last-updated date was shown on either.
- **Recommendation.** Put "check target API against the Help page" in `RELEASE_CHECKLIST.md` with a date, and plan the Flutter upgrade for API 37 before mid-2027. Keep the markets out as recorded in section 3 of the checklist.
- **User impact.** An update rejected for target API blocks urgent fixes.
- **Priority.** Low now, Medium by Q2 2027. **Effort.** S. **Dependencies.** Flutter version policy (`.fvmrc`). **Acceptance.** Checklist line added; next Flutter bump scheduled.

#### K-02. The QR scanner's bundled ML Kit collects diagnostics, which may contradict "no analytics"
- **Problem.** `PRIVACY.md` says "no analytics and no tracking" and "shares nothing with third parties" (lines 11 and 31), and that the camera picture "is not saved, not sent and not shared" (line 27). The QR scan uses `mobile_scanner` 7.5.0, which on Android pulls in the bundled model `com.google.mlkit:barcode-scanning:17.3.0` unless `dev.steenbakker.mobile_scanner.useUnbundled` is set (it is not set in `app/android/gradle.properties`; the plugin's Android build file shows both variants). The app holds the `INTERNET` permission. Google's ML Kit data disclosure lists, for all features, device information, application information (package name and version), performance metrics and per-installation identifiers, each "Used for diagnostics and usage analytics", encrypted in transit and not transferred to third parties; it does not say the data stays on the device or that collection can be switched off, and it does not distinguish the bundled from the Play-services variant. **I did not capture the app's traffic**, so whether this build actually sends it is unverified. The camera image itself is not listed as sent.
- **Evidence, new.** (a) The live Play Data safety page (read in Chrome 2026-12-19, <https://play.google.com/store/apps/datasafety?id=dev.pokercredits.poker_credits>) already declares collection: "Device or other IDs" for Analytics, "App info and performance: Diagnostics" for Analytics, "Personal info: Name" (optional, App functionality), "No data shared with third parties", encrypted in transit, "Data can't be deleted". So the published form says analytics-type data is collected, while `PRIVACY.md` says the app collects nothing, and `docs/RELEASE_CHECKLIST.md` section 3 told you to answer "no data collected". Your privacy policy and your Play form disagree today, whichever is right. (b) The release APK's dex contains `MLKitLoggingOptions{libraryName=common, enableFirelog=true, ...}` and `vision-common ... enableFirelog=true` plus `com.google.android.datatransport` classes, and `libbarhopper_v3.so` (the bundled model): the telemetry code is in the build and switched on. (c) Traffic capture: inconclusive. During about 7 minutes of use with `-tcpdump`, the only DNS names were Android and Google system hosts (gstatic, time, mtalk, connectivitycheck); the scanner screen itself never opened (J-01), so a scan was not exercised and ML Kit's batched upload may simply not have run.
- **Evidence.** `PRIVACY.md:11,27,31`; plugin `build.gradle.kts` lines 73-80 in the pub cache; `app/android/gradle.properties`; <https://developers.google.com/ml-kit/android-data-disclosure> (page last modified 2025-05-14, read 2026-12-19 through a summarising fetch, quotes short); Play Data safety help (answer/10787469): SDK transfers count. The same plugin uses ML Kit on iOS.
- **Recommendation.** (1) Capture the traffic of a debug or release build during a scan to settle it. (2) If it sends: either state it plainly in `PRIVACY.md`, the Terms, the Data safety form and the listings and drop the word "analytics" from the promises, or replace the scanner with an on-device decoder that has no telemetry (a new dependency, so your approval under `docs/AGENT_CODING_GUIDE.md` section 6). (3) If it does not: record the proof in `docs/RELEASE_CHECKLIST.md`.
- **User impact.** "No analytics" is the promise that sets this app apart; an undisclosed diagnostic ping to Google, however harmless, breaks it, and a wrong Data safety form can get a listing flagged.
- **Priority.** High (the public documents already contradict each other). **Effort.** S to align the text, M to replace the scanner. **Dependencies.** Your decision between disclose (make `PRIVACY.md`, the Terms and the listings match the Data safety form you already published) and replace; Play Console edit; `PRIVACY.md` regenerated (the app has a test that fails if Settings > Privacy and `PRIVACY.md` differ). **Acceptance.** A traffic capture on file; `PRIVACY.md`, Terms, Data safety and both listings say the same true thing about the scanner.

#### K-03. Microsoft Store: version-dependent policy, one unverified market list
- **Problem.** The Store Policies page now reads version 7.20 (published 2026-09-15, effective 2026-10-22). 11.14 covers real-world gambling and lists excluded markets (Brazil, Chile, China, Russia, Singapore, Taiwan, United States, Republic of Korea, India); the fetched summary did not address simulated gambling, nor show the 11.10 text the rejection cited (STATUS: 11.10.3, Türkiye). This part came from a model-made summary, not verbatim, so treat it as unconfirmed. 10.1 and 10.1.1 (category and metadata accuracy, verbatim) match the earlier 10.1.21 rejection. STATUS also says it was not checked which markets were unticked in the final submission.
- **Evidence.** learn.microsoft.com/en-us/windows/apps/publish/store-policies, fetched 2026-12-19.
- **Recommendation.** Open Partner Center once, record the market list and the live version in `docs/MICROSOFT_STORE.md`, and re-read 11.10 yourself before the next submission.
- **User impact.** Prevents a third rejection.
- **Priority.** Low. **Effort.** S. **Dependencies.** Owner. **Acceptance.** The doc names the ticked markets and the live package version.

#### K-04. iOS and macOS: unbuilt, unsigned workflow on a side branch
- **Problem.** README and the release checklist say iOS has never been built; `build/ios-sideload` has an unsigned build workflow I did not run. Missing before any App Store use: a privacy manifest (`PrivacyInfo.xcprivacy`), export-compliance decision, signing, and a gambling-guideline review (`RELEASE_CHECKLIST.md` section 4).
- **Evidence.** `git show 65a273f --stat`; checklist section 4.
- **Recommendation.** Owner decision 2026-12-19: no iOS for now. Say "Android, Windows and Linux" in the README and store text, leave `build/ios-sideload` unmerged (or delete it), and keep iOS out of the roadmap. Reopen only with an Apple Developer account and a Mac runner.
- **User impact.** Many friend groups include iPhones; today those players cannot join an Android or Windows host at all, because there is no iOS app.
- **Priority.** Low (iOS out of scope). **Effort.** S (README and listing wording). **Dependencies.** None. **Acceptance.** README, `docs/STATUS.md` and listings name only the shipped platforms.

#### K-05. Documentation and repository drift
- **Problem.** See section 2: stale `AGENTS.md`, 68 tracked test-failure PNGs, history blocks in STATUS that contradict the present, no STATUS line for the iOS branch.
- **Evidence.** `AGENTS.md` versus `CLAUDE.md` (doc map and graphify paragraph differ); `git ls-files | grep -c failures/` returns 68 under `app/test/pages/failures/`; `docs/STATUS.md` line 3 and the "Known gaps in the redesign" block; `git show 65a273f --stat`.
- **Recommendation.** One cleanup commit: regenerate `AGENTS.md` from `CLAUDE.md` (or make it a one-line pointer), `git rm --cached app/test/pages/failures` and ignore it, add a "Current state" summary above the history in STATUS.
- **User impact.** Fewer misleading instructions for the next contributor (human or tool), and a smaller diff noise from regenerated test artifacts.
- **Priority.** Low. **Effort.** S. **Dependencies.** None. **Acceptance.** `git ls-files | grep failures/` is empty; the two instruction files do not disagree.

#### K-06. Listing text: both listings match the app, except the privacy wording
- **Problem.** `packaging/windows/store/listing.md` (the Microsoft text) makes claims I could check: real cards vs cards in the app, play alone at three levels, local-network hosting, encrypted connections, no accounts or ads or analytics, 18+ because it simulates poker, chips without cash value. They match the code and `PRIVACY.md`, with one caveat: "no analytics" is the same claim K-02 questions for Android (the Windows app has no camera scanner). The Play listing, read in Chrome on 2026-12-19, is consistent with the app: it describes real cards or in-app cards, solo at three levels, encrypted LAN connections, 18+ only, chips without cash value, "Rated for 18+, Simulated Gambling, Users Interact", "Updated on Dec 1, 2026". The one mismatch is the Data safety section against `PRIVACY.md` (K-02). I did not review the screenshot images.
- **Evidence.** `packaging/windows/store/listing.md` lines 14-45; Play listing and Data safety page read in Chrome, 2026-12-19.
- **Recommendation.** Resolve K-02; then send me the screenshot set (or let me open the Play page images in Chrome) and I will check them against the current screens.
- **User impact.** The listing is the first screen of the product for most users.
- **Priority.** Low. **Effort.** S. **Dependencies.** Owner pastes the Play text. **Acceptance.** Every claim in both listings is traceable to the app or the privacy policy.

### 4.12 Feel: motion, reactions, effects, smoothness

The emulator pass showed a clear, readable game but a static one. Counts below are from `grep` over `app/lib`.

#### A-01. There is no motion language: panels, numbers and chips snap
- **Problem.** The code has no `AnimatedSwitcher`, `FadeTransition`, `SlideTransition`, `ScaleTransition`, `AnimatedOpacity` or `Hero`; 17 plain `MaterialPageRoute` pushes (the platform default); 19 `AnimatedContainer` (mostly pressed colour), 4 `AnimationController` and 2 `TweenAnimationBuilder`. Stacks and the pot are set in `BrutalNumber` digit boxes and do not count up or down. Bets do not travel to the pot and the pot does not travel to the winner (STATUS "Known gaps": no deal slide, no winner lift). In the emulator captures the YOUR TURN block, the flop and the result panel replace the previous content between two frames. The tokens for a motion scale already exist (`fast` 90 ms, `base` 160 ms, `max` 280 ms, `flip` 460 ms, `dealGap` 260 ms) but few call sites use them.
- **Evidence.** `grep` counts above; `tokens.dart` `BrutalMetrics`; `flip_in.dart` (the one deliberate piece of choreography); emulator `10_bots_acting.png`, `11_after_call.png`, `12_after_fold.png`; STATUS virtual-cards "Known gaps".
- **Recommendation.** Define the look once, in the brutalist spirit: hard-edged, linear or ease-out, no springs, no blur, no overshoot, 90 to 280 ms. (1) Turn banner and result panel: 160 ms slide-and-fade in; (2) stack and pot numbers: 280 ms count to the new value; (3) a bet token slides from the plate to the pot over 200 ms, the pot token slides to the winner's plate; (4) the winner plate gets the heavy 3 px rule for 1.2 s and the pot block pulses once; (5) a 90 ms page cross-fade instead of the platform default on game screens. Everything keeps `BrutalTheme.duration()`, so the OS reduce-motion flag turns it to zero.
- **User impact.** The difference between "a form that tracks chips" and "a table where something happened". This is the largest gap between the current look and the "polished" goal, and it costs no new dependency.
- **Priority.** Medium. **Effort.** M. **Dependencies.** Goldens move; pacing for S-01 must scale these durations. **Acceptance.** Each effect honours reduce motion (zero duration), adds no frame over 16 ms in a profile run on a mid-range phone, and no layout changes during the animation (no scroll jumps at 320x568 or at text scale 1.3).

#### A-02. Haptics and reactions cover two moments out of a dozen
- **Problem.** The haptic code is two cues: a double pulse for your turn and a selection tick for a deliberate tap (`haptics.dart`; call sites only in `player_page.dart:120,250` and `table_page.dart:153,188`). The sound set already marks 18 moments (deal, flop, street, reveal, fold, all-in, win, pot won, out, game won, level up, join, leave ...), so the vibration side is much thinner than the sound side. There is no reaction when you win a pot, bust, go all-in, or a bot goes all-in against you.
- **Evidence.** `haptics.dart`; `sound_cues.dart:10-61`; grep of the 11 call sites.
- **Recommendation.** Add: light tick on fold and check, medium impact on call or raise sent, heavy on all-in (yours or an opponent's in solo), a short triple on winning a pot, a long soft pulse on busting, none for ordinary bot actions. One Settings switch stays (vibration), with the cue list in the Guide.
- **User impact.** Eyes-free feedback; the moments that matter feel different from the ones that do not.
- **Priority.** Medium. **Effort.** S. **Dependencies.** None; Flutter's own `HapticFeedback` (no plugin). **Acceptance.** Each listed event triggers its haptic exactly once, nothing fires while the app is in the background, and the switch silences all of them (unit test with a fake haptics).

#### A-03. Smoothness is unmeasured; a grain texture sits under every page
- **Problem.** No frame-timing result exists in the repository or STATUS. A full-screen repeated grain image (`assets/images/grain.png`, `paper_backdrop.dart`) is drawn under every page, plus `flip` and run-out animations; on a mid-range or low-end phone that is a plausible source of dropped frames, and the emulator (software-rendered) cannot say.
- **Evidence.** `pubspec.yaml` assets; `paper_backdrop.dart`; no profile data found.
- **Recommendation.** Run a `--profile` build on the weakest phone available, play a solo hand and a hosted hand, and record raster and UI frame times in DevTools. If the grain costs more than about 2 ms per frame, cache it as one pre-composited layer (`RepaintBoundary`) or drop it on the game screens.
- **User impact.** Dropped frames on the table are felt more than any missing effect.
- **Priority.** Medium (unverified). **Effort.** S to measure. **Dependencies.** A phone. **Acceptance.** 95th-percentile frame time under 16 ms on a 3 GB phone during a hand, recorded in `docs/STATUS.md`.

### 4.13 Missing features

#### MF-01. The blind clock for in-person tournaments exists in the server but not on the host form
- **Problem.** The room config and engine support a timed blind ladder (`is_tournament`, `blind_level_minutes`, `state.rs:460-465`) and the table already shows "RISE IN", but the host setup page asks only for name, card mode, starting chips, two blinds and a turn timer. `host_page.dart:69` passes `blindLevelMinutes` from a constant and the tournament flag is only used by solo. A home tournament host has to raise blinds by hand.
- **Evidence.** `model/hosting.dart:6-27`; `pages/host_page.dart` form fields; `engine/src/blinds.rs:65-110`; `room/state.rs:460-465`.
- **Recommendation.** Add a "Format" choice to Host setup: Cash game (today) or Tournament (starting stack, level length in minutes from a short list, a default ladder, optional ante), with a visible clock and a short "level up" sound (the cue `level_up` exists). Server rules stay in Rust.
- **User impact.** Tournament night is the main reason people host a chip tracker; this turns the app from "counts chips" into "runs the game".
- **Priority.** High. **Effort.** M. **Dependencies.** None on the wire (fields exist); new strings and goldens. **Acceptance.** A hosted tournament raises the blinds on the clock, survives a pause and a host restart (replay test), and guests see the level and time left.

#### MF-02. No ante from the UI, no straddle
- **Problem.** `ante` is in the config (`hosting.dart:10`, always 0) with no field on the form; there is no straddle at all.
- **Evidence.** `host_page.dart` fields list; `RoomConfig.ante`.
- **Recommendation.** Expose the ante in the tournament format of MF-01 (S). Treat straddle as a separate, optional engine feature (L), only if requested.
- **User impact.** Later tournament levels use antes; cash-game groups ask for straddles.
- **Priority.** Low to Medium. **Effort.** S for ante, L for straddle. **Dependencies.** MF-01. **Acceptance.** An ante is posted every hand, conservation tests include it, and it shows on the table.

#### MF-03. No standings view for a hosted table
- **Problem.** The host table shows plates in seat order; there is no sorted view of who has what, how many are left, or who busted when.
- **Evidence.** Golden `table_betting_phone_portrait` (seat-order plates only); no standings widget under `widget/table/`.
- **Recommendation.** A "Standings" sheet from the table top bar: chips by rank, count of players left, bust order in a tournament. Chips only: no "net result", no "who owes whom", in keeping with the standing no-settlement decision.
- **User impact.** The question asked most often during a long game.
- **Priority.** Medium. **Effort.** S. **Dependencies.** None. **Acceptance.** Ranks update live, ties show equal rank, a busted player shows their place.

#### MF-04. No "coach" for learners in solo
- **Problem.** The app teaches with a 25-step lesson, then drops the player at the table with no help. A new player cannot see their made hand name or what beats it.
- **Evidence.** `lesson_content.dart` (fixed pictures, "the app ranks nothing"); the solo player page (cards, pot, buttons only).
- **Recommendation.** An optional "Coach" toggle on the solo setup form: the server adds the name of your current hand ("Pair of nines") and the best-hand ranking for the board to the view; later, a one-line hint for the legal actions. All of it computed in Rust (the engine and bots crates already rank hands), never in Dart.
- **User impact.** Turns the lesson into practice; widens the audience beyond people who already play.
- **Priority.** Medium. **Effort.** M. **Dependencies.** Additive solo-only view field. **Acceptance.** With Coach off, the view is byte-identical to today; with it on, the hand name matches `hand_rank` for 1,000 random boards (test).

#### MF-05. No hand log or last-hand review
- **Problem.** The only record of what just happened is a one-line ticker and a result panel that disappears (see GM-01). There is no "what happened that hand", on host or solo.
- **Evidence.** `action_ticker.dart`; emulator `12_after_fold.png`.
- **Recommendation.** Keep the last hands' action lists in memory (and, with R12, on the device) and show them in a sheet; see R12 for the local-only history.
- **User impact.** Settles disputes at a real table and helps a solo player learn from a hand.
- **Priority.** Medium. **Effort.** M. **Dependencies.** R12; journal data already exists on the host. **Acceptance.** The sheet lists every action of the last 10 hands in order and matches the journal.

### 4.14 Game mechanics and pacing

#### GM-01. The result of a hand is on screen only a few seconds; no tap to continue
- **Problem.** In solo, the result panel ("Everyone else folded / MAIN POT 1400 Felix +1400") was visible in one capture at t+9.5 s and the next hand was already dealt by t+13.2 s: at most about 3.7 s, and the player cannot hold it. For showdowns with several pots that is short, for new players it is too short.
- **Evidence.** Emulator `12_after_fold.png` frames 3 and 4.
- **Recommendation.** Hold the result until a tap or a timer (3 s at Quick, 6 s at Relaxed), and add a "Last hand" button (see MF-05) that reopens it.
- **User impact.** Reading who won with what is the reward of a hand.
- **Priority.** Medium. **Effort.** S. **Dependencies.** S-01 (speed setting). **Acceptance.** Result stays until tap or the timer, next hand never deals under a visible result.

#### GM-02. Hosted virtual-card tables need a START HAND tap every hand
- **Problem.** The host starts each hand by hand (`host_controls.dart:59`); solo deals the next hand by itself. With cards in the app and everybody ready, that is one avoidable tap per hand for the host, who is also a player.
- **Evidence.** `host_controls.dart:59-75`; solo flow in `room/solo.rs`.
- **Recommendation.** A host switch "Deal the next hand automatically after N seconds" for virtual tables, off by default, never when a pause, a dispute (undo used) or a pending top-up exists.
- **User impact.** Keeps a fast game fast.
- **Priority.** Low to Medium. **Effort.** S to M. **Dependencies.** Additive `RoomConfig` field. **Acceptance.** With the switch on, the hand deals after the delay; it never deals while paused; replay tests cover the timer.

#### GM-03. Solo has one format: freeze-out at 75 big blinds
- **Problem.** The only variety is opponent count, level and blind speed. Stack depth is fixed (1500 chips, `soloRoomConfig`), there is no heads-up duel preset, no turbo or deep-stack option, and no re-entry format.
- **Evidence.** `hosting.dart:15-27`; `solo_setup_page.dart` options (opponents, skill, length).
- **Recommendation.** Add a "Stack" choice (Short 30 bb, Standard 75 bb, Deep 150 bb) and a "Heads-up duel" quick start. Later, a one-rebuy format. All chips-only.
- **User impact.** The cheapest way to add replay value without any retention hooks.
- **Priority.** Low to Medium. **Effort.** S for stack depth. **Dependencies.** Additive solo config. **Acceptance.** Each stack size starts with the stated big blinds; the blind ladder scales; engine conservation tests still pass.

#### GM-04. Bots look identical; their style is invisible
- **Problem.** Bots have names and nothing else (`names.rs`, 27 lines); a player cannot tell a tight from a loose opponent except by playing. Real tables have that texture.
- **Evidence.** `poker_bots/src/names.rs`, `personality.rs` (archetypes exist); solo plate content in `09_dealt.png`.
- **Recommendation.** After about 20 hands at the table, reveal a one-word style note under each bot's name ("tight", "loose", "bluffs"), derived from the bot's own archetype. It rewards attention and teaches reading opponents; it is not a streak or a daily hook.
- **User impact.** A reason to watch the table, in a game about reading it.
- **Priority.** Low. **Effort.** S. **Dependencies.** None. **Acceptance.** The note matches the bot's real archetype; it is absent for the first 20 hands.

#### GM-05. A fixed turn timer, no time bank, auto-fold on timeout
- **Problem.** Hosted tables use one turn time (30 s by default, 0 = off) and `Timeout` folds or checks for the player; there is no extra time for a hard decision.
- **Evidence.** `RoomConfig.turn_time_limit_seconds`; `Command::Timeout` (`command.rs:58`); player golden `player_turn_phone_portrait` (0:21 LEFT).
- **Recommendation.** Two time-bank tokens per player per game (30 s each), spent by a tap on the timer; default on for tournaments.
- **User impact.** Fewer auto-folds on big decisions, fewer disputes.
- **Priority.** Low. **Effort.** M. **Dependencies.** Additive wire fields and a rule in Rust. **Acceptance.** A token adds time once per tap; tokens never rise; replay tests cover them.

#### GM-06. All-in run-outs are slow but flat
- **Problem.** An all-in run-out reveals one street per 1.6 s (`config.rs:137`) with no sense of odds.
- **Evidence.** `config.rs:121,137`; `runout_pacer.dart`.
- **Recommendation.** In virtual-card rooms, show each all-in player's win percentage on the plates during the run-out (computed in Rust with the existing equity code, only for cards already face-up at showdown) and update it every street.
- **User impact.** Makes the best moment of the game feel like a moment.
- **Priority.** Low. **Effort.** M. **Dependencies.** Additive view field; only revealed cards are used, so no secrecy change (the secrecy tests must still pass). **Acceptance.** Percentages sum to 100, equal the equity module's result, and never appear for a player whose cards are still hidden.

## 5. Recommended visual direction

**One direction: keep Editorial Brutalism and tighten it.** It is already distinctive, passes contrast and is coherent across 141 goldens; a re-skin would cost more than every finding above combined and risk the no-scroll layouts. What to keep, change and add:

Keep:
- Paper `#EFE5CF` / Night `#12100F` grounds, ink `#15120F` / `#F2E8D2`, vermilion accent `#B52D14` / `#FF5A36`, felt `#143A2B` / `#0F2E22`, chip amber `#E8A23A` / `#F0AE48`.
- Anton for headlines and numerals, Space Mono for body and data, radius 0, hairline 1.5, heavy rule 3, grain.
- Cards with a light face in both themes; the four-colour deck as a setting.
- The spacing scale 4/8/16/24/32/48 and tap tokens 48/56.

Change:
- **Win tag.** `WINS` becomes an ink-filled tag (ink on paper 14.9:1 light; the dark theme inverts), so red means "your turn / danger" only (V-02). No new hue: red and green have equal luminance here (1.03:1) and would fail for colour-blind players; amber against red is only 1.6:1 in dark, so amber is not a substitute either.
- **Type.** Add `BrutalType.plate = 12` and `BrutalType.numeral` for game plates; remove all 11 px text (S-02, V-01).
- **Targets.** 48 dp is the test floor everywhere; 56 on the Player screen stays.
- **Aliases.** Delete the legacy `signal`, `danger` and `info` getters after migrating call sites, so intent is explicit.
- **Fold.** Quiet fold style when check is free (E-03).
- **Effect colours.** Effects use only existing tokens: ink and paper for emphasis, vermilion for "your turn" and danger, chip amber for money moments (the winner's pot pulse, the pot block; amber with its dark text is 8.6:1 in light and the same pairing in dark). No glow, gradient or blur on any effect (A-01).

Add (nothing else):
- A one-line disclosure caption on Home (O-02).
- A "Game speed" control (S-01).

Not recommended: a gradient, glow, shadow or rounded-corner layer, or a second accent colour.

## 6. Roadmap (12 items, by impact)

Impact notes use: **Protocol** (wire change; additive means optional fields with a serde default, fixtures under `protocol/fixtures/v1` updated, older apps keep working; a version bump is not needed), **Privacy**, **Store**.

**Group 1: correctness, trust and release safety**
1. **R1. Pot oracle and wider fuzz** (E-01). Protocol: none. Privacy: none. Store: none.
2. **R2. Fold guard, then optional take-back** (E-03). Guard: client only. Take-back: server rule, needs your approval (protocol behaviour change with a compat plan: ignored by older clients). Privacy/Store: none.
3. **R3. Show the odd chip, show Undo's depth** (E-02, E-04). Protocol: two additive optional fields (odd-chip share, undo depth). Privacy/Store: none.
4. **R4. Real-device pass** (R-01, P-02, J-01, A-03, X-03). Reproduce the QR scan, measure frames and battery, test the locked screen. Protocol: none. Output decides R10. Privacy/Store: none.
5. **R5. Privacy claims and the release pipeline** (K-02 first, then Z-01, K-01 to K-06, section 6b). Make `PRIVACY.md`, the Terms, the Data safety form and both listings say the same true thing about the scanner; sign GitHub APKs with the upload key; build, sign and upload from CI. Protocol: none. Privacy: wording change or a new scanner. Store: Data safety edit possible; automates Play uploads.

**Group 2: onboarding**
6. **R6. First run: fix the Name trap, shorter path, honest Home** (O-01, O-02). The Name step stays. Protocol: none. Privacy: none. Store: improves the in-app "chips only, 18+" disclosure.

**Group 3: table, host and player UX**
7. **R7. Table setup: tournament clock, ante, lock or unlist, late-join buy-in, standings, auto-deal** (MF-01, MF-02, MF-03, H-01, H-02, GM-02). Protocol: additive `RoomConfig` fields; older hosts ignore them; the tournament fields already exist. Privacy: strengthens "nothing leaves the local network". Store: none.
8. **R8. Raise presets and one-handed actions** (P-01, E-03 layout part). Protocol: additive `TURN_PROMPT` field. Privacy/Store: none.

**Group 4: visual system**
9. **R9. Token adoption and accessibility floor** (V-01, V-02, X-01, X-02). Protocol: none. Privacy: none. Store: helps accessibility scoring.

**Group 5: sound and animation (the feel pass)**
10. **R10. Motion language, haptics, game speed, hand-over beat, split sound switches** (A-01, A-02, S-01, GM-01, M-01). Protocol: additive solo config field for speed. Privacy/Store: none.

**Group 6: solo-mode depth**
11. **R11. Bot readability, coach, formats and difficulty validation** (S-02, S-03, S-04, MF-04, GM-03, GM-04). Protocol: additive solo-only view and config fields. Privacy/Store: none.

**Group 7: light local-only retention**
12. **R12. Session recap, hand log and on-device hand history and stats, achievements that need no server** (MF-05 and the recap). Chips only: every number is a count of chips, never a currency. No streaks, no daily rewards, no push reminders, no leaderboards, no net-result or "who owes whom" view. Data stays in the app's own storage next to the saved game and is wiped by "Forget saved game". Protocol: none. Privacy: `PRIVACY.md` and Settings > Privacy must state what is stored locally, kept in step by the existing test. Store: Data safety unchanged by this feature; the simulated-gambling rating is unchanged; recap wording free of money and "settle up" phrasing (a standing owner decision).

Not scheduled yet, to decide after R10: all-in equity on the run-out (GM-06), time bank (GM-05), straddle (MF-02).

## 6b. Store release pipeline (proposal; I have not changed any workflow)

**What exists.** `ci.yml` runs checks on pull requests and pushes to `main`. `desktop-builds.yml` is a manual run that builds Windows (zip, installer, MSIX) and Linux. **No workflow builds the Android app at all**: APKs and the Play bundle are built on your machine (STATUS). `app/android/app/build.gradle.kts` already reads `android/key.properties` and fails a store build without a key when `REQUIRE_RELEASE_SIGNING=1`.

**What you asked for.** GitHub APKs signed with the upload key, and a pipeline so that new code on `main` updates the Play Store and the Microsoft Store.

**Facts that constrain it.**
- **Microsoft:** ADR-022 (2026-11-08) records that automatic submission was tried and is not possible on this account: the `msstore` CLI needs a Microsoft Entra application with the Manager role, and an individual Partner Center account could not link one (the User management page crashed). I have not re-tested; Microsoft may have changed this. Until it works, CI can only build and attach the MSIX, and you upload it (about a minute, `docs/MICROSOFT_STORE.md` section 5).
- **Google Play:** automatic upload is possible with a service account that has release permission in Play Console (API access), using the Play Developer API through a pinned third-party action or `fastlane supply`. You must create the upload key and the service account; I will not create or store either. Version codes must keep rising (13 is the last uploaded; split-ABI APKs show 4013).
- **Secrets:** the upload key and service-account JSON belong in a GitHub Actions *environment* with you as required reviewer, never in the repository or logs. Play App Signing keeps the real signing key at Google, so a leaked upload key can be rotated through Play support (checklist section 7).

**Proposed design (needs your choices).**
1. **Trigger.** A push to `main` that changes the version in `app/pubspec.yaml`, or a `v*` tag. Not every push: a docs commit must never publish. This keeps "new code on `main` updates the stores" without publishing by accident.
2. **Jobs.** Gates (the existing CI jobs) first; then Android: build a signed AAB and signed APKs (arm64, universal) with `REQUIRE_RELEASE_SIGNING=1`; Windows: build the MSIX with the real identity variables; then a GitHub release with the APKs, the MSIX and `SHA256SUMS`.
3. **Publish.** Play: upload the AAB to the **internal** track automatically, then promote to production on your approval (or straight to production as a staged rollout of 10% and raise it by hand). Microsoft: manual upload unless the Entra link now works.
4. **Safety.** Environment approval before any upload, `concurrency` so two releases cannot overlap, a dry-run input, a check that the version code is above the last uploaded, and a step that fails if the Production countries list changed (the excluded markets are set only in the Console, uploads do not touch them).
5. **Prerequisite.** K-02 resolved first, because a store upload also republishes the privacy statements you have signed up to.

**Questions for you.** (a) Auto-publish to production, or internal track plus your approval? (b) Is the Microsoft Entra link still impossible on your account (check Partner Center > Account settings > Users)? (c) Create the upload key and the Play API service account now?

## 7. Proposals needing my decision (not planned)

- **Take-back window** (E-03): changes who can rewind a hand; server-enforced; needs your approval of the rule.
- **Preset reactions** (a handful of fixed phrases or icons such as "nice hand", "good luck", no free text): adds user-to-user messages over the LAN. Privacy cost low; policy cost: the Play listing already shows "Users Interact", and preset-only messages avoid user-generated text, but it moves the app toward chat, which you excluded. Not planned unless you ask.
- **A "share my result" image** from the recap (R12): the user triggers a system share sheet, so the app itself sends nothing; not planned unless you ask.
- **Online play through the existing cloud mode** (`server/`): technically present, contradicts "no developer-run server" and "nothing leaves the local network", would change the Data safety answers, privacy policy and Terms. Not planned.
- **Localisation**: reach versus maintenance; also needs store listings per language.
- **Run it twice, straddle, bomb pots**: variant rules that add engine and test cost; only if hosts ask.

Already decided on 2026-12-19: keep the Name step; no iOS for now; GitHub APKs signed with the upload key; build the release pipeline (design in section 6b).

I have not planned matchmaking, ladders, accounts, chat or a cosmetic store.

## 8. Top five risks

1. **Privacy statements disagree** (K-02). The live Play form declares analytics-type collection (device IDs, diagnostics), `PRIVACY.md` says nothing is collected, and the release APK has ML Kit telemetry switched on. Traffic not captured, but the documents already contradict each other.
2. **Trust in the pots rests on indirect evidence** (E-01). The engine is probably right (495 tests, one long soak); an independent oracle would make it provable, and the room-level chip check is only a ceiling.
3. **A one-tap FOLD, offered even when checking is free** (E-03): the most likely source of an angry player, with no player-side recovery.
4. **Nothing was checked on a phone**: battery, low-end RAM, frame timing, Wi-Fi drop, locked screen, and the QR scan that did nothing on the emulator (R-01, P-02, A-03, J-01). Every "verified" so far is an emulator or loopback socket, including this audit's emulator pass.
5. **Store policy can change under a live listing**: Play already cut seven markets after publication; Alpha still lists Türkiye; a target-API bump is due in 2027 (K-01, K-03).

Next in line, not in the five: open tables on shared Wi-Fi (H-01) and debug-key-signed sideload APKs (Z-01).

## 9. Unverified, and what I need to close it

Closed in the emulator pass: first-run screens and tap count, solo setup, the empty-name trap, bot pacing and the action ticker, hand result display. Still open, all needing a phone, a second device or content only you can see:

| Question | What to send me |
| :--- | :--- |
| Host showdown and side-pot picking (H) | A recording of a real-cards hand with a side pot, from the host phone |
| Turn alert with a locked screen (P-02) | A recording of a guest phone with 30 s auto-lock, sound and vibration on |
| Battery and memory on real hardware (R-01) | `adb shell dumpsys batterystats` and `meminfo` before and after a 30-minute host session on the lowest-end phone you have |
| TalkBack (X-03) | A recording of a TalkBack session on Home, Join and one player turn (TalkBack is not installed on the AVD) |
| QR scan and scanner traffic (J-01, K-02) | Try SCAN QR CODE on a physical phone; if it opens, a traffic capture of one scan (or tell me and I redo the emulator run with a different driver) |
| Frame timing (A-03) | A `--profile` run or DevTools export from the weakest phone you have |
| Screenshot images on Play (K-06) | Nothing needed if I may open the listing images in Chrome; say yes |
| Whether the sound set was auditioned (M-01) | Your verdict, or "change X"; I cannot listen to audio |

A second emulator pass (hosting with two AVDs or a PC guest, join by code and QR, the host showdown sheet, rebuy and seat flows) is possible if you want it; it still cannot answer the phone-only rows.

## 10. Sources

- Google Play, Real-Money Gambling, Games, and Contests: <https://support.google.com/googleplay/android-developer/answer/9877032>
- Google Play, target API level policy: <https://support.google.com/googleplay/android-developer/answer/16561298> and requirements page <https://support.google.com/googleplay/android-developer/answer/11926878> (the second known only through a search summary)
- Google Play, Data safety: <https://support.google.com/googleplay/android-developer/answer/10787469>
- Microsoft Store Policies 7.20: <https://learn.microsoft.com/en-us/windows/apps/publish/store-policies>
- Repository evidence: file and line references inline above; test runs 2026-12-19 on branch `improve/ux-audit`.
