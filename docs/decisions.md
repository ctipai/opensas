# decisions.md — settled design decisions (ADR-lite, one line each)

Grep this before touching a shared file. Manager appends when a reconcile
settles something; devs may propose but the manager merges. Violating one of
these caused real regressions (see D-001).

Only project-wide decisions belong here. A rule that concerns one PROC or one
function is written as a comment next to the code that implements it (module
header or function comment), with its guard and its check.

- D-001 `writeCsv` (io.zig) is SHARED by PROC EXPORT and the libname TARGET
  engine — scope any behavior change to the caller, never the shared writer
  (BUG-csvregress broke 18 programs by editing the writer for one caller).
- D-002 Fail-loud policy: an unsupported statement/PROC/feature errors visibly
  and non-zero; silent no-op is forbidden (clinical: silent success is the
  dangerous failure).
- D-003 Negative tests exercise error paths via the captured diagnostics
  reporter, never a real `process.exit`/abort child (TEST-quietnoise, twice).
- D-004 Macro expansion INTERLEAVES with execution: flush-and-execute at
  `run;`/`quit;` boundaries so CALL SYMPUT feeds later `%do` in the same body
  (BUG-macrointerleave — this took studybench 0/27 → 26/27).
  **ADDENDUM (GH#13 CALL EXECUTE): suppress that interleave flush while expanding
  a CALL EXECUTE argument.** `macro.expandForExecute` deliberately saves and
  nulls `exec_ctx`/`exec_fn` before scanning the argument: macro language
  elements execute immediately, but generated SAS statements must be queued
  until after the DATA step finishes (Macro Language Reference p.123). If the
  D-004 flush stayed live here, a generated `data ...; run;` would execute
  re-entrantly in the middle of the calling step, which is the exact timing GH#13
  forbids.
- D-005 Preserve directory LIBNAME sources. [files: src/main.zig, src/io.zig]
  Do not write native/CSV output beside an existing `member.xpt`.
  `writeLibOutputs` skips datasets still represented by the same object
  recorded in `loaded_ro` (`shouldPersist` checks identity, not contents).
  Directory outputs otherwise use authoritative `.sas7bdat` plus a CSV
  sidecar; `io.member_exts` reload priority is `.sas7bdat`, `.xpt`, `.csv`.
- D-006 Hermetic suites (unit/corpus/programs) live in `zig build`; env-heavy
  acceptance benches (study data, absolute paths, minutes) live in `scripts/`.
  Every bench-found interpreter bug gets distilled into a committed fixture.
- D-007 Bench verdicts gate on OBS COUNT before PROC COMPARE — "No unequal
  values" on 0 common obs is a false pass (BUG-studybench-falsepass).
- D-008 File I/O uses portable `std.fs` (cwd().createFile/openFile), never raw
  `std.posix.openat`/`AT.FDCWD` — Windows target has no posix AT layer
  (BUG: BUILD-windows).
- D-009 Exit-code contract. [files: src/diag.zig, src/main.zig, src/wasm.zig]
  0 = clean run; 1 = user-program error in SAS 9.4 terms; 2 = a detected opensas
  defect or unimplemented feature. A gap outranks a user error if both occur.
  Downstream routing: 1 → check the SAS program; 2 → file an opensas issue.
  Valid SAS that opensas cannot execute stays 2 even when real SAS succeeds.
  Classify the error condition, not confidence in detecting it; fix false
  positives in the detector. The same error condition must have the same rc
  across execution paths.
  Exception: an executed ABORT ABEND/RETURN overrides the normal classification
  with its return code, including 0 (`abort return 3` exits 3). It has no effect
  if its step is skipped: default SYNTAXCHECK can skip it after an earlier step
  error; NOSYNTAXCHECK can make it reachable (D-024).
  Check: `diag.exitCode` and `main.processExitCode` tests.
- D-010 The board carries OPEN work only; after a task passes the authoritative
  gate, clear its ID from dependent tasks (unblocking any whose last dependency
  is now satisfied), then remove its line from `jira.md` the same tick. Do not
  retain DONE lines or maintain a separate archive file:
  `git log -p -- jira.md` is the audit trail; snapshot = one tick (AGT-ticklog).
- D-023 **PROTECTED BRANCHES ARE HUMAN-MERGED THROUGH PRS** (team decision
  2026-09-14). Before running the manager, a human creates and checks out a
  non-protected working branch. The manager commits there and may push only that
  current branch; it never switches to, commits on, pushes to, force-updates, or
  merges `main`/`master`, and it never creates or merges a PR. After every
  authoritative green landing, the manager pushes the current working branch. A
  fixed GitHub issue closes only after its green fix commit is successfully
  pushed there, with branch + SHA in the closing comment; a failed push leaves
  the issue and jira task open. When the human stops the manager, it gates and
  pushes any remaining working-branch commits, then reports the branch and tip
  SHA. The human opens the PR, reviews it, waits for PR-triggered CI, and merges
  manually. Releases/tags are also human-controlled.
- D-011 **NO CONFIDENTIAL DATA IN THE TREE** (user decision 2026-08-17, at
  open-sourcing; supersedes the old "repo stays private" ruling). No client
  name, study identifier, subject data or client-derived program logic anywhere
  in the repo — code, comments, fixtures, docs or board. Fixtures use invented
  or published sample data only. When a real program motivates a fix, record
  its SHAPE ("an SDTM AE program does X"), not its source. Historical board
  prose is redacted to neutral placeholders (`sponsor`, `STUDY-01`) rather
  than deleted.
- D-012 PROC SQL DELETE `*` (2026-07-09, #61 REVERSES #41/#53 which were WRONG):
  SAS 9.4 leniently ignores a stray `*` in DELETE and executes it — treat
  `DELETE * FROM t` as `DELETE FROM t` (emit a non-fatal note). Proof: a real
  SDTM LB program golden. The prior fail-loud MSG-sqldeletestar (caa5113) is
  removed. Exception to D-002 fail-loud: real SAS accepts this, so we must too.
- D-013 Chained comparison `x < y < z` = `(x<y) and (y<z)` (2026-07-23, doc-finder
  tick216 + Language Reference: Concepts p.136 Table 6.6 fn.8: "An exception... when two comparison
  operators surround a quantity... x<y<z is evaluated as (x<y) and (y<z)").
  opensas's AND-chaining (parser_expr.zig:236-248 + chained_cmp fixture) is
  CONFORMANT SAS 9.4 — NOT a non-conformant extension. BUG-chainedcmp's premise
  (that SAS is left-assoc `(5>4)>3`=0) was WRONG; the "arbitration" is resolved:
  keep AND-chaining, do not flip to left-assoc. Verified `5>4>3`→1.
- D-014 Skip only handled mid-step globals.
  [files: src/parser.zig, src/main.zig, src/proc.zig]
  PROC and DATA-step loops skip mid-step globals only via
  `parser.isMidStepSkippable` (hoisted + LIBNAME pre-pass + inert; D-022) —
  not `isGlobalKw`, not the hoist predicate alone. Widen skip only when the
  handling path (and any required diagnostic) is updated in the same change;
  never keep a private keyword list. Goal: legal globals must neither hard-error
  nor silently lose their effects. Check: parser.zig D-014 layering test.

- D-022 **X AND `ODS <destination>` ARE INERT BY DESIGN — AND THE TWO THAT ARE
  OBSERVABLE FROM OUTSIDE THE SESSION CARRY A NOTE, SO D-002 HAS AN EXPLICIT
  CARVE-OUT INSTEAD OF AN IMPLICIT ONE** (2026-08-26, GH#83 part 1
  BUG-xstmtsilentnoop; the entry `jira.md`'s Phase-G holdout audit asked for, so
  these stop reading as debt forever). Two separate rulings, one entry:
  (a) **INERTNESS, SETTLED, NOT DEBT.** `X 'command';` parses and does NOT run
  the OS command, and an `ODS <destination>` statement is accepted as a listing
  no-op for alternate destinations (opensas renders ONE output stream).
  ODS LISTING can be closed and reopened. Overall and LISTING-specific SELECT
  and EXCLUDE lists route implemented, named procedure objects. TRACE ON/OFF
  reports producer-supplied identities and BY paths for CORR and UNIVARIATE.
  The ODS OUTPUT registry in `src/ods.zig` defines which typed datasets a
  procedure can produce. An unmatched output name gives a warning and leaves
  the target dataset uncreated. A documented statistical object that still
  lacks a producer gives a gap diagnostic. The remaining output coverage is
  tracked in FEAT-base-stat-results. The grammar in `docs/sas9.4.ebnf`
  documents the supported ODS forms and marks the X command as parsed and inert.
  Native statistical graphics are a separate file output. The CLI writes SVG
  for supported plot requests when a graphics directory or ODS Graphics is
  explicitly enabled. ODS GRAPHICS OFF suppresses that output. An explicit
  CLI directory takes precedence over LISTING GPATH. Native graphs honor the
  listing selection and emit their own TRACE identities, including BY and table
  paths. Numerical ODS OUTPUT capture stays independent of graph selection.
  Embedded interpreters supply their own plot consumer. Destination rendering
  is a separate facility.
  (b) **BUT INERT MUST NOT MEAN SILENT.** `isInertGlobalKw`'s doc-comment
  justifies the whole set as *"Real SAS global statements a batch interpreter
  cannot observe"*. That justification is TRUE for RUN/QUIT, GOPTIONS, SASFILE,
  PAGE/SKIP and DM's windowing commands (clear, editor, output-window), and it is
  **FALSE for exactly two**, which therefore emit a NOTE:
  **X** — the side effect is on the FILESYSTEM, outside the session
  (`data _null_; x "mkdir /tmp/d"; run;` gave zero output at rc 0 and no
  directory), and **DM with a FILE/OUT command** — log/output redirection, where
  the user's downstream log check reads a file nobody wrote. Silence there is a
  D-002 violation: accepting an inert statement must still preserve its required
  diagnostic, as D-014 requires; skipping it must not hide an unperformed effect.
  **A NOTE, NEVER AN ERROR — this is the load-bearing half.** An ERROR would
  errhalt (BUG-errhalt) and skip EVERY LATER STEP of any program that
  legitimately contains an X statement: one legal statement kills the run, which
  is precisely D-014. The rc must not move. Corollary for anyone widening this:
  note only what is observable — a substring match on "out" would have noted the
  commonest DM idiom in the corpus (`dm 'log;clear;output;clear'`, whose "output"
  is the OUTPUT WINDOW) for nothing, so the predicate matches WHOLE WORDS.
  **RESIDUAL, deliberately left (main.zig is another owner's, GH#83 part 2):**
  the NOTE fires at the MID-STEP sites only (`parser.zig` noteUnexecuted, from
  parseProgram's global swallow and parseStmtRaw's x/dm arm). A TRUE OPEN-CODE
  `x "…";` / `dm log "file …";` — i.e. one that follows a completed step — is
  segmented by `main.zig` (`isXStmt` :1142 → handleGlobal, `isInertGlobalKw`
  :1148) and STILL EXITS SILENT. Probed both ways, not assumed (D-021): a
  standalone file with no step falls into the anonymous `data _null_` fallback
  and DOES note, which is why this needs saying. GH#83 part 2 already holds
  main.zig for the open-code-vs-mid-step recognizer split — the open-code NOTE
  belongs in that pass, calling the same emitter. Until then
  `tests/corpus/open_code_stmt_allowlist` is UNCHANGED and correct: it exercises
  the open-code path only.
- D-015 Compatibility target is SAS 9.4; later products are not evidence.
  [files: src/functions.zig, src/main.zig]
  Implement only what applicable SAS 9.4 evidence supports. Viya or other later
  products do not count, and a name that is a format/informat in 9.4 is not
  thereby a function: `WEEKU()`/`WEEKW()` stay loud (9.4 has only the
  `WEEKUw.`/`WEEKWw.` formats). Accepting a name 9.4 rejects is a silent
  superset: a typo or foreign call computes a plausible value where real SAS
  errors. Never tick EBNF/function trackers for such names.
  Conflicting passages: first confirm they cover the same feature and scope
  (e.g. system option vs PROC statement option). Then a passage with a
  maintenance-release marker ("Starting in the third maintenance release",
  `9.4M6`) outranks an unmarked restriction, which may describe an older
  release (SORTSEQ=LINGUISTIC as a system option). Before rejecting on a
  restriction, grep the same chapter for such a marker.
  Cannot tell if a name is in 9.4: do not implement it and do not call it a user
  error. Report a gap (rc 2) and record what was searched and the open question
  at the code site for human ruling (D-018).
  Check: functions.zig test "GAP-weekufn".
- D-021 **A LOUD GUARD PROVES NOTHING UNLESS SOMETHING REACHES IT — AND TWO BUGS CAN
  CONCEAL EACH OTHER** (2026-07-29 tick426, generalised by the manager after the same
  shape appeared FOUR times in one session). The pattern: a guard exists, is correct,
  and is never executed, so the suite is green and the defect it was written for is
  live.
  - `BUG-hashofhashexplicit`: the nested-hash guard lived inside `collectArgs`, which
    two of the three producers never call — and a THIRD producer (the `dataset:` bulk
    load) never reached argument collection at all.
  - `BUG-declaredobjnamevalue`: the fix at the general expression point still left
    `put h;` fabricating a missing, because a PUT item is an `ast.PutItem` and never
    reaches eval.
  - `REVERT-infileendmultirec`: deleting the multi-record clause left the suite FULLY
    GREEN, because every END= fixture reads DATALINES and is caught by the instream
    clause first — half the guard was dead as far as the tests could tell.
  - `BUG-pointredefinesnobs`, the sharpest case: `set a b point=p;` DOES raise a loud
    error at p=4 — but the canonical idiom takes its loop bound from `nobs=`, and the
    under-reported count meant the loop stopped at 3 and **never reached the guard**.
    Result: 3 of 5 observations, exit 0, no diagnostic. **The under-count made the
    guard unreachable and the guard's existence made the under-count look harmless.**
  Practical rules. (1) When you add a guard, name the producers that reach it and
  check EACH — "the other path fails loud" is a claim to verify, not to assume; a
  comment asserting it has been wrong here. (2) **A mutation that fails to redden is a
  FINDING**: it means no test drives that path, so delete the code and see what
  survives before believing the coverage. (3) When two defects are filed on one
  statement, probe them SEPARATELY before fixing either — the compound can be silent
  while each half alone is loud.
- D-020 **THE PAGE-MARKER RULE IS NOT "THE NUMBER BEFORE THE MARKER" — IT IS THE
  VOLUME'S STATED OFFSET** (2026-07-29 tick415, from @coder-f4, after SEVEN
  off-by-one page corrections in one session). The habit everyone learned here is
  "a page FOOTER belongs to the PRECEDING page, so the number just above the
  `=== pdf N ===` marker is the previous page". That is right for seven of the eight
  volumes and **WRONG for the Statistical Procedures volume**, which carries
  its page number in a **RUNNING HEADER**: the number *follows* its marker and
  belongs to *that* page (`=== pdf 411 ===` then `408 ! Chapter 4: The UNIVARIATE
  Procedure`, offset **+3**, so 411-3 = 408 ✓). Its provenance header says both
  facts outright. **So the position heuristic reverses per volume and the only
  check that always works is arithmetic: nearest marker minus THAT VOLUME'S stated
  offset, then confirm against the printed number wherever it sits.** Offsets seen
  so far: Procedures Guide +49, Statements Ref +11, Formats/Informats +13, Macro
  Ref +15, SQL User's Guide +15, statistical +3. Treat a page number quoted by
  another agent — even a verified one — as unverified: two agents re-checked a
  colleague's verified page tonight and both found it off by one.
  **AMENDMENT (tick423, @coder-mo): THE OFFSET ITSELF CAN BE OFF BY ONE, because
  some extractors index PDF pages from ZERO.** Language Reference: Concepts' stated +18 gives pdf 535 for
  printed p.517, but the text sits under `=== pdf 534 ===` — pdf 535's footer reads
  `518 Chapter 21`. The printed number was right and the arithmetic was right; the
  BASE was 0. So the final authority is always **the printed number visible on the
  page you are quoting**, not the marker and not the offset — use the arithmetic to
  FIND the page and the printed number to CONFIRM it. This is the fourth distinct
  species of citation error tonight (wrong page, wrong volume, wrong site, wrong
  vintage — now wrong INDEX BASE) and the second that no amount of footer-versus-
  header care would catch.
- D-019 **REPRODUCE BEFORE YOU DISPATCH — AN ID GREP IS NOT ENOUGH** (2026-07-29
  tick410, after SIX stale board lines in one session, one batch that was 100%
  stale, and two double-dispatches earlier in the week). The existing pre-dispatch
  check was: grep the completed-task history and `git log` for the ticket ID.
  **That check passes cleanly on an already-fixed ticket**, because a fix often
  lands under a DIFFERENT id — the dev finds the real root, names it after that,
  and the originating line is never closed. All five tickets in the tick306 exec
  batch greped clean and all five were already fixed by later landings. So the rule is:
  **for any ticket older than roughly ten landings, RUN ITS REPRO on a
  clean-rebuilt binary before writing the charter.** It costs one build; a wrong
  dispatch costs a 30-60 minute dev slot and, worse, produces a confident dev
  hunting a bug that is not there. Corollary observed the same tick: a stale
  ticket's `[owns:]` line is stale too — BUG-hashattrput named exec.zig and the
  actual fix had to live in parser.zig, so an ownership reservation made from an
  old line can lock the wrong file. Related: `[[verify-backlog-todo-before-dispatch]]`.
- D-018 Distinguish unsupported features from invalid input using evidence.
  [files: src/main.zig, src/format.zig]
  Absence from local manuals alone is not a user error (rc 1). A candidate with
  supporting evidence but unresolved version/platform coverage stays a gap
  (rc 2), with the evidence recorded; established illegal values and typos are
  rc 1 (D-009). Do not gap arbitrary unknown names merely because nothing
  excludes them. Derive closed option lists in full from the applicable
  reference (both missing valids and wrongly admitted ones). Check a
  restriction's maintenance release before using it to reject (D-015).
- D-017 **A STDOUT DIFFERENTIAL MUST CLEAN THE TREE BETWEEN PASSES** (2026-07-29
  tick398, promoted from @coder-ex's tick397j slice note where it would have been
  lost). The differential — run every `tests/**/*.sas` on a baseline binary, then on
  the patched one, diff the two stdout sets — is now the standard proof that a change
  moved nothing it should not have, and several devs run it per landing. It has a
  built-in false positive: **fixtures that WRITE FILES leave residue, so the second
  pass reads the FIRST pass's output and reports a mover that is not one.** @coder-ex's
  1900-file run first showed FOUR (`append_charwidth`, `bug_filenamemidstep`,
  `datasets_delete_disk`, `libname_readarms`); re-run individually with the tree
  cleaned between passes, TRUE MOVERS WERE ZERO. So: clean between passes, and treat
  any mover whose fixture writes a file as unproven until re-run in isolation. The
  failure mode is the dangerous direction — it manufactures phantom regressions, which
  costs a dev its whole budget chasing them, and worse, teaches the next reader that
  the differential cries wolf.
  **AMENDMENT (tick424, QA): A DIFFERENTIAL MUST REPRODUCE THE RUNNER'S WORKING
  DIRECTORY, NOT JUST ITS FILE LIST.** QA's first pass ran each fixture with cwd set
  to the fixture directory; **45 fixtures use repo-root-relative paths** and silently
  took an error path instead of exercising their subject. The comparison stayed
  VALID — both binaries behaved identically — but coverage was quietly weaker over
  those 45, which is the failure mode a clean result cannot show you. Re-run with the
  correct cwd: one mover, already accounted for. Worth keeping about the METHOD: QA
  reached this by forming the WRONG hypothesis first (sibling residue, i.e. D-017
  itself) and testing it — residue explained two of three observations, cwd explained
  all three. A hypothesis that explains MOST of the evidence is the one most likely to
  stop a search early.
  **SECOND AMENDMENT (tick436, QA): ONE PROGRAM PER CASE, OR AN ERRHALT WILL EAT YOUR
  ANSWERS.** QA's first MODIFY-audit run put ten probe cases in one program; an errhalt
  on case C put the run into syntax-check mode and **silently skipped cases D through
  G**, so it had four fewer answers than it believed. Restructured to one program per
  case, each with a fresh library, every result read back by a SEPARATE PROCESS — 33
  cases. The general rule: **a probe harness whose own failure mode is SILENCE will
  report success on work it never did.** That is the same shape as the cwd amendment
  above and as D-021: the dangerous harness bug is not the one that cries wolf, it is
  the one that quietly narrows coverage while the summary still reads clean. Corollary
  for anything that measures stored data: read it back from a separate process, because
  a listing produced by the same run is not evidence about a file.
  **THIRD AMENDMENT (tick438, QA): A HARNESS THAT FILTERS DIAGNOSTICS MANUFACTURES
  "SILENT" FINDINGS, exactly as one that BATCHES cases manufactures missing ones —
  and BOTH present as an ABSENCE.** QA's scope-audit rig summarised stderr with
  `grep -E 'ERROR|UNSUPPORTED'`. Two PROC SQL cases therefore looked SILENT
  (`update a set x = "notanumber"` replacing a real value with missing at rc 0), and
  it was one step from filing two silent-data-destruction findings. The unfiltered
  stream carried `NOTE: Invalid numeric data, 'notanumber'` — both CONFORMANT, since
  invalid numeric data in SAS is a NOTE plus missing at rc 0. **Rule: when a finding's
  evidence is "nothing was reported", check the RAW stream before believing it.** Two
  harness bugs in two consecutive audits, both signalled by absence — which is the
  pattern worth internalising: our diagnostics live on stderr and our comparisons
  mostly read stdout, so absence is the cheapest thing for a harness to fake.
  **FOURTH AMENDMENT (tick444, QA): WHEN AUDITING A RULE, USE THE RULE'S OWN
  PREDICATE — NOT AN APPROXIMATION OF IT.** QA's ambiguous-marker audit grepped
  `expect-rc` and reported two offenders, **one of them in its own prose**; the
  harness's marker is `expect-rc:` WITH THE COLON, so both were false. Re-run with
  the rule's actual predicate: zero. That is the THIRD time in one session that QA's
  own measurement pattern, rather than the code, produced a finding — the other two
  being the cwd and the filtered-stderr amendments above. Taken together they are one
  lesson: **an audit is a program, and its bugs look exactly like results.** Anything
  a sweep reports should be reproducible by the checked thing's own definition, not by
  a grep that resembles it.
  For audit sweeps, **the baseline is the head of the PREVIOUS sweep** — no gap,
  no double coverage — and it must be verified an ancestor with
  `merge-base --is-ancestor` rather than assumed.
- D-016 A TRACKER STATE IS NOT AN ACHIEVEMENT — verify a phase actually MOVED in the
  cycle before claiming it in release notes (2026-07-25, caught by the user):
  the v0.6.0 draft listed "Phase F is complete" as a headline highlight. It is a true
  statement — 468 implemented / 147 truly-infeasible / 0 unticked — but the tracker read
  **468/0/147 at v0.4.0, at v0.5.0 and at v0.6.0**: it had not changed in two releases.
  The manager had *discovered* the completeness mid-cycle (by counting the tracker for
  the first time) and wrote the discovery up as if it were the cycle's work. **Rule: for
  any phase/metric claimed in release notes, diff it against the PREVIOUS TAG
  (`git show v<prev>:<tracker>`) and quote the delta, not the absolute.** Phase G was
  the one that actually moved this cycle: 158/204 -> 185/205. Corollary: a git tag
  annotation cannot be corrected without force-moving a pushed tag, which this project
  does not do — so fix the GitHub release body and state the discrepancy openly.
- D-024 **THE POST-STEP-ERROR STOP-ALL IS BATCH'S DEFAULT AND STAYS THE DEFAULT —
  `OPTIONS SYNTAXCHECK|NOSYNTAXCHECK` IS THE DOC-MANDATED CONTROL, NOT A DEFAULT
  FLIP — AND THE FAILING STEP GETS THE SAME HALT NOTE THE SKIPPED STEPS GET**
  (2026-09-14, GH#3 ISS-steperrhalt, manager ruling on the issue). Language
  Reference: Concepts pp.170/177-178 make error-stop MODE-DEPENDENT: the non-batch
  half (SAS Studio, windowing) stops only the failing step — which is what the
  issue's reporter observed — while the batch half skips every later step. opensas
  MODELS BATCH, so the stop-all remains the DEFAULT (the BUG-errhalt rationale: a
  truncated intermediate must not flow on into a plausible-looking clinical
  dataset — a real MH run wrote 310 wrong obs to TARGET; CLIN-failloud, D-002).
  The option is the documented control, wired exactly like NONOTES/FMTERR in
  handleGlobal (`diags.syntax_check`, default ON): `options nosyntaxcheck;` lets
  later independent steps run for the rest of the run — in either position, since
  global statements still apply while steps are being skipped — and `options
  syntaxcheck;` re-arms mid-program. The option changes WHICH steps run, never
  the exit code: a NOSYNTAXCHECK run with a step error still exits 1.
  **Mechanics worth keeping:** exec.zig's compile gates and commitOut's
  not-replaced rule key on hasStepErrors() believing main already skipped
  anything older ("hasStepErrors() is this step's alone", exec.zig). Letting
  steps run past an error breaks that invariant, so main SPENDS the stale
  step-error class before each later step (diag.zig `spendStepErrors`): the
  diagnostics stay recorded and loud (log + rc unchanged), only the poison is
  spent — otherwise the option would change nothing observable, because the next
  DATA step would halt at compile and its output would be withheld. Verified by
  probe: under NOSYNTAXCHECK the failing step's replace is still withheld
  ("was not replaced because this step was stopped") while a later clean step
  replaces the member, making a later ABORT reachable as required by D-009:
  `abort return 3` after a step error exits 3 under NOSYNTAXCHECK, 1 under the
  default (the rc still requires its step to
  RUN). Parity, same ruling: real SAS ends the FAILING step ITSELF with
  `NOTE: The SAS System stopped processing this step because of errors.`
  (trailing period included, per Examples 8.2/8.4/8.8, LR:Concepts Ch.8) —
  opensas printed that NOTE only for SKIPPED steps; it now prints it for both,
  so a log reader can tell "this step failed" from "this step was never
  attempted". The old bare wording (no period) was unpinned by any golden or
  test — corpus diffs stdout, the NOTE lives on stderr.
- D-025 **A CATALOG METADATA FIELD (`Alignment:` et al.) IS A CLAIM TO VERIFY,
  NOT ORACLE — THE ENTRY'S DETAILS PROSE AND A RUNTIME DIFF ARE THE ONLY
  ORACLES** (2026-09-14, GH#11 ISS-e8601rightalign, a shipped regression from
  the GH#2 width fix). The Formats and Informats entry for E8601DTw.d
  (docs/sas94-formats-informats-ref.txt ~L8038, printed p.200) carries
  `Alignment: Left` in its header block, and the GH#2 fix implemented exactly
  that: w>19 padded on the RIGHT. Real SAS 9.4 (user-provided SAS Studio run,
  reproduced before dispatch per D-019) RIGHT-justifies: `put(x, e8601dt26.)`
  stores `"       2025-01-16T13:53:00"` — 7 LEADING blanks — provable two ways
  inside one log line: `length()` returns the position of the last non-blank,
  so leading padding pins len=26 where trailing padding collapses to 19, and
  `$quote30.` prints the blanks INSIDE the opening quote. The entry's Details
  section says NOTHING about w>19 padding, so the header field was not
  implementing any textual rule — it is wrong for this purpose or does not mean
  PUT-function padding direction at all. **Rule: when a catalog header field
  (Alignment, Category, Restriction, …) points one way and the Details prose or
  a runtime diff points the other, the header field LOSES — implement the
  runtime and record the field as verified-wrong here, so no future reader
  (human or agent) "fixes" it back from the doc.** Concretely, pinned for the
  E8601DT family: w=16 omits the seconds (Details note, p.200 — kept), w≥19
  renders the full 19-column `yyyy-mm-ddThh:mm:ss` body, EVERY padded width
  blank-pads on the LEFT (right-justifies), and the w=17/18 seconds-less rung
  right-justifies too (needs-oracle: 17/18 never probed on real SAS — see the
  renderE8601Dt ponytail comment). The informat side (w=16 slicing) is
  unaffected. Fixture: tests/corpus/gfmt_e8601dt.sas pins len 16/19/20/26 plus
  the `$quote30.` discriminator line. Addendum (2026-10-30, BUG-8601dzalign /
  BUG-b8601dtdefwidth): the E8601DZ probe is now in, and it confirms the rule
  is FAMILY-wide for the ISO 8601 datetime write formats: despite
  E8601DZw.d's `Alignment: Left` header (p.204), real SAS right-justifies both
  offset rungs (`e8601dz26.` stores one leading blank before the 25-column
  `+00:00` body; `e8601dz22.` stores two before the 20-column `Z` body). B8601DT
  is the same theme from the BASIC side: Formats Reference p.152 gives Default
  width 19, and real SAS `put(x,b8601dt.)` stores four leading blanks before
  the 15-column `yyyymmddThhmmss` body. So do not use catalog Alignment metadata
  to left-pad/right-pad any ISO 8601 family member; trust Details prose plus a
  runtime diff, and default widths from the entry's width table unless runtime
  disproves them. Fixtures: tests/corpus/gfmt_e8601dnz.sas pins E8601DZ
  right-justification, and tests/corpus/gfmt_writebatch.sas pins B8601DT's
  width-19 default.
- D-026 **A LEADING-ZERO ALL-DIGIT DELIMITED COLUMN TYPES NUMERIC — LIVE SAS 9.4
  EFI WINS OVER AN UNRECORDED LOCAL CHOICE** (2026-10-19, GH#29
  BUG-importleadingzero, manager-validated repro against live SAS). `readDelimited`
  (io.zig) — the ONE inference loop shared by PROC IMPORT DBMS=CSV, DBMS=DLM, and
  the libname `.csv` engine — used to keep a column character when any value had a
  significant leading zero (`hasLeadingZero`: `007` stays `007`), a deliberate
  "don't renumber zero-padded ids" choice. But live SAS 9.4 EFI types an all-digit
  column with leading zeros NUMERIC (`informat code best32.` in the contents
  output) and reads `0001` as `1`: zero-padded ids ARE renumbered by real IMPORT,
  and the local choice was never recorded here — an unrecorded deviation, so it
  lost. The `hasLeadingZero` disjunct is deleted; the numeric test is now
  `parseF64(f) == null` alone. **Scope boundaries, both live-SAS-true:** a MIXED
  column (`0001`,`12`,`abc`) stays character — `abc` forces it — and an all-digit
  column WITHOUT leading zeros was already numeric and stays. Do not "restore" the
  zeros: a future reader who finds `007` printing as `7` in a golden is looking at
  this decision, not a bug. **Downstream note:** the lenient char-LENGTH-before-SET
  coercion (exec.zig `seedColumnsOf`, the SDTM `length …; set src;` schema-pin
  exception) exists precisely because CSV inference hands numeric-typed columns to
  steps that declare them `$n`; MORE columns now arrive numeric, which is the case
  that leniency was built for — its upgrade-to-strict path (readers carrying real
  types) is unchanged. Pins: io.zig test blocks BUG-csvnumtype / BUG-importdlm /
  BUG-importdelimread; corpus import_leadzero.sas (contents Type=Num + print 1/2)
  with the mixed control import_leadzero_mixed.sas; goldens re-derived under this
  rule: import_dsd, import_dlm, import_newline_hdr (subjid), global_stmt_opts and
  libname_engine (libname-engine `site`). The doc-finder tick223 claim that
  `007` stays character is overturned by this entry.
- D-027 **PROC EXPORT (DBMS=CSV) PRESERVES ATTACHED FORMATS — AND AN OVERTURNED
  ADJUDICATION IS REVERSED EXPLICITLY, NEVER QUIETLY ROUTED AROUND**
  (2026-10-19, GH#25 BUG-exportcsvfmt, reversing the in-tree NOTE-exportformatraw
  verdict the old export_ignores_formats.sas pinned). The old ruling read the
  Procedures Guide EXPORT chapter's generated EFI code (`format <var> best12.;`
  for every numeric) as "EXPORT strips formats". That evidence was
  NON-DISCRIMINATING: both worked examples feed SASHELP.CLASS, whose numerics
  carry NO formats, so the generated lines re-state the source data — they
  never showed a format being removed. Live SAS 9.4 says the opposite, three
  independent ways: a real EFI log for SASHELP.CARS preserves
  `format MSRP dollar8.;` / `format Invoice dollar8.;` (best12. appears only
  beside columns with no format to preserve); runtime corroboration — comma
  separators show up in exported CSVs exactly for COMMA/DOLLAR-formatted
  columns, which BEST12. never emits; and the standard community answer to
  "keep my date format when exporting" is "attach the format", and it works.
  **Rule: the EXPORT CSV path renders every formatted numeric exactly as
  `put var fmt.` would, trims the LEADING width padding (EFI writes the value,
  not the field: dollar10.2 exports `$8,765.40`, not `  $8,765.40`), and routes
  the rendered text through the same DSD quoting a char field gets (a rendered
  `$8,765.40` contains the delimiter). BEST12. is only the DEFAULT for
  numerics with NO format; a missing stays EFI's missing (empty / lettered)
  even under a format — BUG-exportmissing and NOTE-exportspecialmiss keep
  their verdicts. Scoped per D-001 to `writeCsvExport` ONLY: the libname
  TARGET engine's CSV stays format-free; making IT format-aware is a separate
  ruling if ever wanted. Corollary: a golden fixture derived from a doc
  example must state what the example DISCRIMINATES — the old fixture pinned
  "formats ignored" off an example whose input had no formats to ignore, and
  its very NAME then argued for the wrong verdict.** Fixture:
  tests/corpus/export_applies_formats.sas (yymmdd10.→2021-03-15, date9.→
  15MAR2021, dollar10.2→DSD-quoted `$8,765.40`, formatted missing → empty,
  BEST12. controls `wide`/`ratio`; io.zig unit test pins the internal writer
  unchanged).
- D-028 CREATE TABLE: every body item is a column definition unless it starts
  with `constraint <name>`.  [area: sql] [files: src/sql.zig]
  Rule:  SAS 9.4 parses each body item of `CREATE TABLE (…)` not prefixed
         `constraint <name>` as `name datatype [attrs]`. The datatype must sit
         directly after the column name, at paren depth 0; a type word nested in
         a predicate does not count. A missing or misplaced datatype gives
         ERROR 22-322/76-322, no table, step NOEXEC (rc 1 per D-009). Do NOT
         restate this as "reject items that start with a constraint keyword" —
         that spelling is wrong both ways (keywords are legal column names once
         a datatype follows; a typeless `create table t (id);` is the same error).
  Except: `ALTER TABLE … ADD` accepts a bare clause and auto-names it (`_PK0001_`).
  Why:   oracle real SAS 9.4; SQL Procedure User's Guide ch.4 p.143;
         docs/sas9.4.ebnf `col_def` is already positional.
  Check: tests/corpus/sql_bare_table_constraint.sas,
         tests/corpus/sql_bare_check_type_bypass.sas.
- D-029 SAS/STAT procedures live in `src/stat/`, one file per PROC by default;
  complex procedures may use a subdirectory (user decision 2026-11-06).
  Reuse the existing interpreter and PROC dispatch; keep new implementations
  out of `src/proc.zig`. Separate computation from parsing and rendering, and
  extract shared numerical/modeling helpers as needed. Create files as features
  land, not as empty placeholders.
  Why: keep procedures maintainable while sharing algorithms.
- D-030 **DISPLAYED NUMBERS ROUND A VALUE JUST BELOW A DECIMAL TIE UP**
  (FEAT-base-stat-results; SAS 9.4 M9 reverses BUG-wdroundtie, which rounded
  the exact stored double: `put(2.675,8.2)` is 2.68, not 2.67), in w.d, COMMA,
  DOLLAR, Z and BEST alike. Rule, measurement and the known d > 0 exception
  (`ponytail:`): comment of format.zig `scaledRoundExact`.
  Check: format.zig test "w.d and BEST round a double just below a decimal tie
  up"; tests/corpus/fmt_round_below_tie.sas.
- D-031 **PROC PRINT OF A DATA SET WITH NO OBSERVATIONS PRINTS NOTHING**
  (FEAT-base-stat-results; reverses the "tick155 0-obs" habit of printing the
  bare column header). SAS 9.4 M9: no title, no header, with or without NOOBS,
  and `NOTE: No observations in data set WORK.E.` in the log. A misspelled
  VAR/ID/SUM name is still an ERROR. [files: src/main.zig]
  Check: tests/corpus/print_0obs_sum.sas, po_sort_empty.sas,
  supplemental/stat_results_univ_empty_output.sas.
- D-032 **ONE SAS CALENDAR (src/calendar.zig): GREGORIAN, WITHOUT 29 FEBRUARY
  IN 4000, 8000, 12000, 16000 AND 20000** (BUG-leap4000; measured on SAS 9.4
  M9). functions.zig, format.zig, io.zig and eval.zig all call calendar.zig.
  Do NOT add another conversion. Kept as SAS has it: YRDIF and DATDIF on the
  ACT bases count plain Gregorian days (4000 is a leap year).
  Check: calendar.zig test; tests/corpus/date_leap4000.sas.
- D-033 **A RESULT THAT MAY DIFFER FROM SAS 9.4: FIX IT, OR WARN, OR RECORD THE
  ACCEPTED DIFFERENCE NEXT TO ITS CODE** (user rulings). A completely wrong
  result must be fixed. A small deviation may ship when the step logs a
  WARNING ending "the estimates may differ from SAS 9.4."; values, listing and
  rc stay as computed. A difference the user accepted, with or without that
  warning, is recorded in a comment next to its code (what differs, how much,
  the ruling, the "do not tune" guard), never as a program in
  tests/corpus/pending/: that directory holds only cases that must still be
  fixed, and a fixed one moves to supplemental/. Never tune a constant, a
  tolerance or a starting value to one sample to hide a difference or silence
  the warning; replace an inferred rule only with measured SAS behaviour.
- D-034 **AFTER A STEP ERROR THE SKIPPING IS WIDER THAN THE MANUAL'S SYNTAX CHECK
  MODE, ON PURPOSE** (user ruling; extends D-024). Language Reference: Concepts
  ch. 8 (pp. 177-178) lets PROC DATASETS and PROC CONTENTS still run in syntax
  check mode, and says an error inside DATA _NULL_ does not enter the mode, so
  later steps run. opensas skips every later step in both cases, as in D-024:
  a step that fails must not be followed by steps that build on its missing
  output and look like normal results. `options nosyntaxcheck;` is the way to
  keep going. The reference SAS server used for comparisons is not batch mode:
  never use it to settle a difference of this kind.
- D-035 A failed allocation ends the run: one line `ERROR: OutOfMemory`, exit 2.
  [area: runtime] [files: src/oom.zig, src/main.zig]
  Rule:  every allocator comes from `src/oom.zig`, which wraps its backing
         allocator so a failed allocation calls the CLI's handler at once: it
         prints the output and diagnostics so far, then `ERROR: OutOfMemory`
         last, and exits 2 (an opensas limit, D-009). No later step runs and
         no output of one is written. A `catch` never turns `OutOfMemory` into
         a missing value, a blank, a 0 or "not found"; a site that cannot
         return the error calls `oom.unrecoverable()`. The interpreter runs on a
         thread whose 64 MiB stack is reserved up front, so the stack cannot
         fail to grow under an address-space limit. A regex match that would
         recurse past 48 MiB of that stack stops its step with an ERROR (the
         pattern is too deep to match), never SIGSEGV. That covers a pattern
         that backtracks deeply and one nested very deep that does not (16,000
         nested groups: base gave a result). The bound is bytes of stack, so
         a Debug build, whose frames are larger, stops at a shallower nesting
         than a release build.
  Except: without a handler (unit tests, the wasm build) the error propagates,
         and there a site that cannot return it (`oom.unrecoverable()`, a
         `catch unreachable`) panics.
  Why:   a value computed without the memory it needed is a wrong value that
         exits 0; the language gives a program no way to see the failure.
  Check: `zig build oom -Doptimize=ReleaseFast` (tests/oom/oom_test.py, Linux).
- D-036 A PRX id is valid only in the step whose PRXPARSE gave it, or, made in
  open code, for the whole run.
  [area: functions] [files: src/prx.zig, src/functions.zig, src/exec.zig, src/macro.zig]
  Rule:  a PRX function or CALL routine given a numeric id that no PRXPARSE
         of the running step gave (never given, an earlier step's, or a number
         a pattern given as text used up) logs ERROR "Argument 1 to the <F>
         function is not a valid regular expression id" and stops the step.
         A missing id or one below 1 still gives a missing result. A step's
         patterns are freed when it ends; id numbers keep counting across
         steps, so the numbers PRXPARSE returns are unchanged. Every PRX call
         given a pattern as text, CALL PRXFREE included, uses up an id number.
  Except: an id `%SYSFUNC(PRXPARSE(...))` makes in open code (`%let rx=...`)
         was made by no step: it lives for the run and every step can use it.
         The run's setup pass expands the program once and throws the text
         away, so such a PRXPARSE runs twice. The setup pass expands exactly
         as the run does: its patterns work until it ends, then are dropped
         (also when it ends by an error). Their id numbers stay used up, as
         they always were, so only the id the program received is valid.
  Why:   answering "no match" for an id that names nothing is a wrong value
         at exit 0. Real SAS frees a step's regular expressions at its end; the
         stopping ERROR is our choice for the use of an invalid id.
  Check: tests/corpus/prx_id_scope.sas, prx_id_text_used.sas,
         prx_sysfunc_id.sas, prx_free_text_id.sas, prx_sysfunc_pre_pass.sas,
         prx_setup_*.sas.
- D-037 A transport member whose columns are all text reads its blank
  records before its last record with a value; INFILE RECFM=F LRECL=n reads
  fixed-length records as they are.
  [area: io] [files: src/xport.zig, src/parser.zig, src/exec.zig]
  Basis: the owner's rule of 2026-12-04: opensas changes only where it very
         likely has a bug and the fix is SAS behaviour, or where it lacks a
         documented SAS function or option. Each part below names its
         evidence; where SAS behaviour is not established, the reader keeps
         exactly what it did before, and the entry says so.
  Rule:  the XPORT reader is the reader before this entry with one change.
         The old reader ends a member with no stated count at its first
         all-blank record (blanks or NULs). For a member whose columns are
         all text, if a record with a value follows that record, every record
         up to the last record with a value is read, the blank ones included.
         Evidence: TS-140, "9. Data records": "There is ASCII blank padding at
         the end of the last record if necessary. There is no special
         trailing record." (the version 8 layout note says the same): a blank
         record before a record with a value is data, and the old reader lost
         it, and every record after it, at exit 0. A record with a value holds
         a byte other than a blank, a NUL, a CR or a LF.
         Every other file reads exactly as before, in its output, its log and
         its exit code: a member with a numeric column, a member with a
         stated version 8 count (a version 8 file is read by %XPT2LOC only:
         D-038), a text-only member with no blank record
         before a record with a value (its closing blank records are dropped,
         as before), and any bytes after a member (a LF, a CR LF, NULs,
         blanks, other bytes). The change applies only where the section is
         as a writer pads it: the bytes after its last whole 80-byte block
         hold no value, and no header of a later member lies inside it.
         Otherwise the member reads as before. This includes an unpadded
         section, or one followed by bytes that are not whole 80-byte blocks.
         A differential fuzz of 15,360 made-up files (version 5 and 8;
         text-only, numeric and mixed members; 1 to 3 members; padded and
         unpadded sections; tails of 0 to 200 bytes; stated, zero and absent
         counts) holds this against the reader before this entry.
         INFILE RECFM=F with LRECL=n reads records of exactly n bytes with no
         line-end handling: a LF, a CR or a CR LF is a byte of the record.
         Evidence: "INFILE Statement: UNIX", RECFM=: "F: fixed format. That
         is, each record has the same length."; the version 8 layout note
         reads a transport file with `infile mytest recfm=f lrecl=80`. A
         record is read in pieces, so memory follows the file, not LRECL=.
         LRECL= outside 1 to 1,073,741,824 is a user error (rc 1): the UNIX
         page gives "The maximum length is 1G". Whether SAS's bound is
         1,073,741,824 or 1,073,741,823 is not shown by a page; this reads 1G
         as 2 to the 30th.
  Except: smallest behaviours, SAS behaviour not established:
         - Bytes appended after a padded member in whole 80-byte blocks that
           hold a value cannot be told from records: the change reads them
           as records when a blank record precedes them. This happens only
           with a file that has foreign bytes appended.
         - A RECFM=F file whose last record is shorter than LRECL= is a gap
           (rc 2): no short record is read, and the file is not called
           invalid.
         - RECFM=F without LRECL= (SAS takes its default: 256 on the UNIX
           page), RECFM=F on in-line data, and the other forms the UNIX page
           lists but V (D, N, P, S370V, S370VB, S370VBS) are gaps (rc 2).
           RECFM=V keeps the refusal every RECFM= had before: the UNIX page
           says "If RECFM=V, then the value for the LRECL= option determines
           the maximum record length. Records that are longer than the
           specified length are truncated.", which is not implemented. So do
           FB, VB, U and any other value: "INFILE option RECFM is not
           supported", rc 1. A LRECL= that is no whole number under RECFM=F
           is a user error, as RECFM= was. Without RECFM=F, LRECL= stays
           ignored whatever its value. FILENAME RECFM= is unchanged.
         Known limit: a text value that holds "HEADER RECORD*******" at an
         80-byte boundary still ends the member there, as before.
  Why:   ending the member at its first blank record lost every record after
         it at exit 0: a silent wrong value. SAS 9.4 was not available to run.
  Check: tests/corpus/xport_text_only_blank_records.sas,
         xport_v8_text_only_blank_records.sas,
         xport_v8_text_count_blank_records.sas, xport_trailing_bytes.sas,
         xport_extra_blank_blocks.sas, infile_recfm_f.sas,
         infile_recfm_f_short.sas, infile_recfm_gap.sas,
         infile_recfm_f_no_lrecl.sas; the D-037 unit tests in src/xport.zig,
         src/parser.zig and src/exec.zig.
- D-038 The XPORT engine reads version 5 only; %XPT2LOC reads version 5 and 8.
  [area: io] [files: src/xport.zig, src/xpt2loc.zig, src/macro.zig, src/main.zig, src/exec.zig, src/io.zig, src/dsfns.zig]
  Basis: the owner's rule of 2026-12-04: opensas changes only where it very
         likely has a bug and the fix is SAS behaviour, or where it lacks a
         documented SAS function or option; where the documentation is silent,
         the smallest behaviour, named. The fork's version 8 read through the
         XPORT engine was definitely not SAS behaviour, and %XPT2LOC is a SAS
         autocall macro opensas lacked.
  Rule:  LIBNAME ... XPORT and every path through the engine (SET, MERGE,
         PROC CONTENTS, PROC COPY, OPEN, EXIST, a directory library's .xpt
         member) reject a file whose first header is LIBV8: nothing is read,
         nothing is written. Evidence: "Record Layout for a SAS Version 8 or 9
         Data Set in SAS Transport Format", "Differences between Version 6 and
         Version 8 File Types": "The header records for Version 8-style
         transport files are all different from their Version 6 counterparts
         in order to ensure that the files are rejected by the XPORT engine and
         recognized differently by the %XPT2LOC macro." A version 5 file reads
         exactly as before (D-037).
         `%xpt2loc(libref=work, memlist=_all_, filespec=)` does what SAS's
         published source of the macro does (Usage Note 46944, "New SAS
         transport format and tools available": xpt2loc.sas as attachment 9,
         fusion_46944_9_xpt2loc.sas.txt, and xptcommn.sas as attachment 10,
         fusion_46944_10_xptcommn.sas.txt, the version with OTHER='N' in its
         $MEMWANT format; attachment 5 of xpt2loc.sas and 3, 5 and 8 of
         xptcommn.sas are earlier versions): "%macro xpt2loc(libref=work,memlist=_all_,
         filespec=);", "This macro should be able to handle V5 transport
         files written by the XPORT engine. It should also handle V8 extended
         transport files written by the companion loc2xpt macro." src/
         xpt2loc.zig models the macro's walk of the file, 80 bytes at a time,
         and builds the data sets its generated DATA steps build:
         - MEMLIST= is read character by character as %make_memwant_fmt reads
           it: quotes, a doubled quote, a closing N after a quote, a blank
           outside quotes ending a name, each name upper-cased and cut to 32
           characters (the format's `start $32`), _ALL_ every member. A member
           named N is a name, not the end of a literal. A %STR-quoted blank in
           the MEMLIST= value is a blank: an assumption, named (the macro
           takes each character with %QSUBSTR and tests it with %TRIM; no
           page found says that %TRIM trims a quoted blank). Which characters
           are blanks: SAS's page for
           %TRIM ("%TRIM and %QTRIM Autocall Macro", SAS 9.3 Macro Language:
           Reference: "Trim trailing blanks.") does not say, and %TRIM's
           source is not among the attachments; opensas takes only the space
           as a blank (an assumption, named), so a tab, CR or LF is part of a
           name. An empty MEMLIST= reads no member and says nothing: the
           CNTLIN step's implicit OUTPUT writes one row, start=' ', and
           OTHER='N' leaves every other name out. The macro writes each name
           into `start=upcase(left("&memname."))`: an even run of double
           quotes in a name is the string's doubled quote, one `"` in the
           name (`'a""b'` is the name A"B, no member, no error); an odd run
           ends the string early, a syntax error, and opensas gives an ERROR
           and reads nothing.
         - A header is its 48-byte prefix (`buffer=:'HEADER RECORD*******
           MEMBER  HEADER RECORD!!!!!!!'`), tested in the macro's order.
         - The member name is 8 bytes in version 5 and 32 in version 8; the
           data set label is the descriptor's 40 bytes at 113.
         - NAMESTR: the v8 long name at 89, the label used only when
           0 < label length <= 40 (`if 0<label_len<=40`), a format or
           informat written only when its name length is 8 or less, with `$`
           put before a character variable's name that lacks one, then the
           width if not 0, a period, the decimals if not 0. A numeric of
           length 2 has length 3 (`if vartype=1 and l=2 ... then l=3`) and is
           read with its 2 bytes.
         - LABELV8 and LABELV9: each entry applies to the variable of its
           name (LABEL, FORMAT and INFORMAT statements on that name), not to
           its number; a LABELV9 format or informat text is used whole, as
           written. The entry is read into `buffer`, a $512 variable, so its
           bytes past 512 are lost; the name is kept to 32 bytes ($32), the
           label to 256 ($256), a format and an informat to 50 ($50).
         - A NAMESTR type other than 1 or 2: the macro writes the NAMESTR's
           own length (`put 'length ' nliteral +1 c l ';'`, with no `$`) and
           `input X $ASCIIw.`; no page shows what SAS's step then does.
           opensas gives an ERROR (below), the smallest behaviour, named.
         - The count: `substr(buffer,49,15)`, 15 characters; fifteen zeros
           are no count, anything else is read with `15.` and is exact, in a
           version 5 OBS header too. Without one, `fobslobs`:
           floor(records * 80 / record length), and when a record is under 80
           bytes the records inside the last 80-byte record that are all
           blanks (`ne ' '`: a zero byte is not a blank) are dropped from the
           end ("a legitimate observation with all blanks will be
           discarded").
         - The generated step (`if _n_=1 then input @firstobs @; input ...
           @@; output; if _n_=nobs then stop;`) reads the count's records from
           the first record after the OBS header; a count over the records
           there reads on to the end of the file (into a later member, as the
           step does), never past it. Text is $ASCIIw.: every byte is data,
           NUL bytes too; a numeric is IBM floating point, its missing values
           the macro's XPRTFLT keys.
  Except: each a difference from the source or the smallest behaviour where
         the documentation and the source are silent, with its reason:
         - A count of 0 or less, or with a fraction: stated (as %LOC2XPT
           writes 0, `put(nobs,15.)`, for a member with no observation) or
           computed by fobslobs (a version 5 member with no record before the
           next member, or one all of whose records lie in its last 80-byte
           block and are all blanks). `_n_=nobs` is never true and the source's step
           reads to the end of the file, decoding a later member's headers and
           records as observations. opensas reads to the end of the member's
           own records. Reason: the source's result there is another member's
           bytes as data, which no file means; for the last member both read
           the same.
         - A member with no variable: the source divides by a record length
           of 0 and its step has an INPUT with no variable. opensas makes the
           data set with no observation.
         - The count and the NAMESTR and LABELV8/LABELV9 counts are read as
           blanks around a sign, digits and one decimal point; SAS's `15.`,
           `6.` and BESTw. informats also read other forms (an exponent).
           Text no informat reads is no count, as SAS makes it missing.
         - Bytes after the last whole 80-byte record are not records of the
           walk (its getbytes would read them as a short last record). The
           generated step reads them where its count reaches them, as RECFM=N
           does (a stated count over the records, or a count of 0 or less in
           the last member), but no observation they leave incomplete.
         - A short numeric (3 to 7 bytes) is zero-filled to 8 before it is
           decoded and before the missing keys are compared: the source's
           XPRTFLTw. lookup at those widths is not shown.
         - A LABELV8/LABELV9 entry naming no variable of the member applies
           to nothing. In the source its FORMAT statement would add a
           numeric variable of that name; the smallest behaviour.
         - A format or informat the session lacks, or a text that is no
           format name (a damaged NAMESTR): SAS's generated step stops on it
           (FMTERR, or a syntax error). opensas makes the data set with the
           format it can read attached, and a missing one's ERROR comes when
           a step uses it. Reason: the read does not look formats up.
         - A member whose generated step SAS cannot run, each an ERROR, rc 1,
           naming the file and the cause (the smallest message): a member or
           variable name that is not a SAS name under VALIDVARNAME=V7 and
           VALIDMEMNAME=COMPAT (blank, or a name literal the macro would
           write), a character length not 1 to 32767, a numeric length not 2
           to 8 (1 is an error), a type other than 1 or 2, two variables of
           one name, a member with no
           or two OBS headers, and a file that ends inside a descriptor, the
           NAMESTRs or a LABELV8/LABELV9 section. The members before it are
           made; none after it, as SAS's batch run checks the later steps
           only (OBS=0) after the first error. A missing count where the
           NAMESTR or LABELV8/LABELV9 header needs one is the same ERROR.
         - Not reproduced: the generated code and its log; the WORK.CNTLIN
           data set; the $MEMWANT and XPRTFLT formats; the temporary filerefs
           INPTSTMT, METADATA and SASCODE; the global macro variables DCB,
           V6COMP and SINGMEM. Reason: opensas reads the file itself and
           generates no code.
         - Where the call runs: a limit of opensas, not SAS behaviour (the
           owner's ruling of 2026-12-05). The call runs where the macro layer
           reaches it, after the text before it has run, and leaves no text;
           SAS's macro generates DATA steps there. It runs in one form only,
           and every other call is refused. The form is four tests, made on
           what opensas holds when the macro layer reaches the call
           (xpt2locMayRun in src/macro.zig); each fails closed:
           1. Open code: the call is in the program's own text as the
              top-level scan reads it (the chunk Session.expandExec was given,
              compared by address and length). Not in a macro's text, an
              %INCLUDE file, a value (%LET, %PUT, %IF, %DO, %SYSFUNC and the
              other functions, a macro's or another %XPT2LOC's argument), the
              re-scan of a quoting function or %UNQUOTE, an open-code %IF or
              %DO block, or CALL EXECUTE's text.
           2. The first text of its line: in the program text, only blanks and
              tabs stand between the last line feed before the call (or the
              program's start) and the call.
           3. No macro quoting before it. The quoting functions are %STR,
              %NRSTR, %QUOTE, %NRQUOTE, %BQUOTE, %NRBQUOTE, %SUPERQ, %UNQUOTE,
              the Q functions %QSCAN, %QSUBSTR, %QUPCASE, %QLOWCASE, %QLEFT,
              %QTRIM, %QCMPRES and %QSYSFUNC, and the QK functions %QKSCAN,
              %QKSUBSTR, %QKUPCASE, %QKLOWCASE, %QKLEFT, %QKTRIM and
              %QKCMPRES. The test is a flag, set:
              - by the source text: one of these names, in any case, right
                after a `%`, anywhere in the program text before the call
                (in a comment, a literal, a macro that is never called, an
                argument: run or not), in an %INCLUDE file or an autocall
                member the macro layer read, in CALL EXECUTE's text, in any
                text handed to the interpreter, and in the argument of the
                DATA step function RESOLVE when it runs (SAS's RESOLVE runs
                macro calls; opensas's does not), and in a macro variable's
                value when it is set (`%let v=%&f(a);` with f=str leaves the
                text `%str(a)` there: the macro layer does not run a call
                whose name is built from a macro variable; whether SAS does
                is not confirmed by a source);
              - when the macro layer reads one of these names as a macro call,
                wherever the text comes from;
              - when CALL EXECUTE text is refused for its %STR, %NRSTR,
                %QUOTE, %BQUOTE, %NRBQUOTE or %UNQUOTE, with its own ERROR
                before it is read.
              The macro layer masks a quoted character with a marker byte
              (0x01 to 0x08, 0x0E to 0x17); written in the program itself,
              such a byte hides a character from the tests as quoting would,
              and test 4 refuses any of them. So no program hides quoting
              from the rule: the flag is set, or test 4 refuses. DOSUBL is
              not supported by opensas (its step ERROR skips the call, below).
           4. Where a statement starts: each text handed to the interpreter
              before the call (a step flushed at its RUN; or QUIT;, a chunk's
              remainder, CALL EXECUTE's text, and the text not yet run when
              the call is reached), read from a statement start, surely ends
              where a statement starts both as SAS reads it and as the
              interpreter reads it (lexer.zig). Where the two readings
              differ, or SAS's is not confirmed by a source, the text is not
              sure. Read as sure:
              - a `;` ends a statement outside a quoted literal (either
                quote, a doubled quote staying inside) and a comment; the
                literal (SAS 9.4 Language Reference: Concepts, Character
                Constants) and the /* */ comment, which "can contain
                semicolons or unmatched quotation marks" (SAS 9.4 Macro
                Language: Reference, %* Macro Comment Statement,
                Comparisons), are read as the interpreter reads them;
              - a `*` comment statement holding no quotation mark and no /*,
                which runs to its `;` for SAS and for the interpreter;
              - DATALINES, CARDS or LINES (aliases: SAS 9.4 Statements:
                Reference, DATALINES) where a statement starts in a DATA
                step, followed by blanks or tabs and `;` and nothing more on
                its line: the data lines run to the line that holds `;` in
                column 1 and nothing more but blanks, tabs and a CR ("Data
                lines cannot contain semicolons", "Use a null statement (a
                single semicolon) to indicate the end of the input data",
                DATALINES);
              - DATALINES4 or CARDS4 (aliases, DATALINES4) the same way, to
                the line that holds `;;;;` in columns 1 through 4 and nothing
                more but blanks, tabs and a CR ("Follow the data lines with
                four consecutive semicolons that are located in columns 1
                through 4", DATALINES4).
              Not sure, so the call is refused, and every later call once the
              text was handed over:
              - a marker byte;
              - a literal or a comment still open; text that ends inside a
                statement or data lines;
              - a /* inside a /* */ comment (the interpreter ends the comment
                at the first */; that SAS does is not confirmed);
              - a `*` comment holding a quotation mark or /*: SAS tokenizes
                it, so it "cannot contain semicolons or unmatched quotation
                marks" (%* Macro Comment Statement, Comparisons) and a quoted
                `;` does not end it; the interpreter reads it raw to its
                first `;`;
              - a %* comment holding a quotation mark or /*: SAS's
                "Quotation marks within a macro comment must match" and a
                quoted `;` does not end it (%* Macro Comment Statement); the
                macro layer ends it at its first `;`;
              - LINES4, PARMCARDS or PARMCARDS4 where a statement starts:
                LINES4 is an alias of DATALINES4 for SAS, and the interpreter
                reads no data lines after any of them;
              - a data keyword outside a DATA step (no DATA statement since
                the last RUN, QUIT, PROC or data lines): SAS reads data lines
                as "the last statement in the DATA step" (DATALINES); what
                it reads elsewhere is not confirmed;
              - a data keyword followed by anything but blanks or tabs and
                `;` (a comment, `=`, a line end), or by more text on its line
                after the `;` (the interpreter ignores it; SAS is not
                confirmed);
              - data lines holding a quote or /* (the macro layer and the
                program's chunker read a literal or a comment from there);
              - an ending line not in column 1: ` ;;;;`, a tab or a CR before
                it, ends the data for the interpreter, which trims the line,
                but is data for SAS; ` ;` after DATALINES: SAS's data lines
                hold no `;`, and where SAS then ends them is not confirmed;
              - a `;;;;` elsewhere in a line of DATALINES4 or CARDS4 data, or
                a `;` elsewhere in a line of DATALINES, CARDS or LINES data
                (the interpreter keeps the line as data; SAS is not
                confirmed);
              - text after the `;` or `;;;;` that ends data lines (the
                interpreter does not read it).
           After a step error, the call is skipped as a step is (D-034): it
           reads nothing and writes or replaces no data set, and the log
           says "The SAS System stopped processing this step because of
           errors." SAS's macro would generate DATA steps there, which
           D-034 skips. `options nosyntaxcheck;` lets it run, as it does a
           step.
           The text before the call that has not run yet runs first, as at a
           step boundary, so an unfinished step before the call ends there.
           A refused call is one ERROR, "%XPT2LOC is supported only as the
           first text of a line in open code, with no macro quoting before
           it", exit 2 (D-009), after any ERROR the interpreter gave for text
           that ran before it. The run ends there as at %ABORT in a macro:
           the text not yet run (an unfinished step, complete statements not
           yet handed to the interpreter) does not run, nothing after the
           call is expanded or run, and the call reads no file and writes or
           replaces no data set. A DATA step that queued the call by CALL
           EXECUTE runs to its end; the text it queued does not run. The
           setup pass runs nothing. What SAS does with each refused call is
           not confirmed by a source.
         - Not a call: written in the program text (not in a macro
           statement's value) inside a single-quoted literal, a /* */ comment
           or a %* comment, the call is not read by the macro layer; nothing
           is read and nothing is said. SAS does not resolve a macro
           variable reference in single quotation marks (Macro Language:
           Reference, printed p.38); for a macro call there and in comments,
           SAS's behaviour is not confirmed here by a source.
         - Limits older than %XPT2LOC, of the macro layer for any macro call,
           where a call written as the first text of a line is not resolved
           and the interpreter reports "unexpected character '%'" (rc 1),
           nothing read: after data lines holding an apostrophe or /* (the
           macro layer reads a literal or a comment on from there); after the
           word RUN or QUIT where a statement starts with no `;` before the
           call (`run %xpt2loc(...)`: the text up to the next `;` goes to the
           interpreter as that statement unread for macro calls, which also
           reports the statement it ran into); and a call held in a macro
           variable's value set by CALL SYMPUT and written as `&cv` (the value
           is not read again for a macro call). What SAS does in each is not
           confirmed by a source.
         - Messages: a positional parameter is "More positional parameters
           found than defined." (the macro processor's message as SAS logs
           show it). The others are the smallest messages that name the
           cause, no SAS page found showing them: a missing file "Physical
           file does not exist, <path>", an unassigned fileref "No logical
           assign for filename <name>.", an unassigned LIBREF= "Libref <name>
           is not assigned.", an undeclared parameter "The keyword parameter
           <NAME> was not defined with the macro.", a keyword given twice
           "The keyword parameter <NAME> was given a value twice.", a
           MEMLIST= name with an odd run of double quotes "%XPT2LOC: a MEMLIST= name holds
           an unpaired double quote", no
           FILESPEC= "%XPT2LOC: FILESPEC= is required". Each is rc 1.
         - A file with no transport header creates nothing and says nothing,
           as the macro's walk finds no header.
         - An ERROR for a version 8 file through the engine names the file
           and %XPT2LOC: no SAS page found shows that log.
         %LOC2XPT is not added: the fork writes version 5 only.
  Check: tests/corpus/xport_v8_engine_rejects.sas, xpt2loc_members.sas,
         xpt2loc_members_blanks.sas, xpt2loc_count.sas, xpt2loc_errors.sas,
         xpt2loc_direct.sas and xpt2loc_direct_crlf.sas (the one form),
         xpt2loc_not_a_call.sas, xpt2loc_after_step_error.sas,
         xpt2loc_after_step_error_nosyntaxcheck.sas, the
         xpt2loc_gap_*.sas (one refused place each, with
         xpt2loc_gap_pending_text.sas, xpt2loc_gap_pending_datalines.sas,
         xpt2loc_gap_callexec_pending.sas, xpt2loc_gap_halt_sql.sas and
         xpt2loc_gap_halt_global.sas for the text not yet run, which does
         not run), the four xpt2loc_limit_*.sas, xport_v8_read.sas,
         xport_v8_longmember.sas, xport_v8_text_only_blank_records.sas,
         xport_v8_text_count_blank_records.sas, exist_xport_member.sas; the
         D-038 unit tests in src/xpt2loc.zig, src/xport.zig and src/macro.zig;
         a differential test of %XPT2LOC against a model of the source
         (6,000 generated and damaged files, 0 unexplained differences);
         generated programs that place the call in each class (must run,
         must refuse), with no call run where it must be refused.
