#!/usr/bin/env python3
"""Out-of-memory behaviour of the opensas binary, run in child processes.

    python3 tests/oom/oom_test.py zig-out/bin/opensas          # or: zig build oom
    python3 tests/oom/oom_test.py zig-out/bin/opensas prxchange memory   # some checks

The unit tests cannot set a resource limit, so this script runs the binary in a
child process under an address-space limit (RLIMIT_AS, as `ulimit -v` sets it)
and checks the one rule a failed allocation has: the run ends with one line
`ERROR: OutOfMemory`, exit code 2, and writes no output of a later step. A run
that has the memory it needs is exactly the run an unlimited one is.

For each class of allocation site (a PRX call with a pattern as text, with an
id, PRXCHANGE, PRXPOSN after a match, PRXPARSE, the text functions, a hash
ADD, PROC SORT, a transport read, a transport write, a regex backtrack deep
enough to need megabytes of stack, OPEN and EXIST of a member) a program exercises that site in a loop. The script finds the smallest
limit at which the program runs, then runs it at limits below and around that
point. Every run must be either exit 0 with the unlimited run's log and outputs
byte for byte, or the out-of-memory stop. A PRX-heavy step is swept across at
least 40 limits the same way.

The memory check runs a step that reads one distinct non-ISO date text per
record through PRX and text functions, at 10,000, 100,000 and 300,000 records
and as 20 steps in a row, and holds its peak RSS (wait4) to the peak of a step
that only reads the same records, plus MEMORY_BOUND_MB; and 20 steps that each
build a hash of every record to one such step, plus the same bound.

Every child runs under a limit (8 GB at most), so nothing here can take the
machine's memory. Linux only (RLIMIT_AS, wait4). Made-up data only.
"""

import os
import resource
import shutil
import subprocess
import sys
import tempfile

CAP_MB = 8 * 1024
OOM_LINE = "ERROR: OutOfMemory"

# A source of distinct non-ISO date texts, one per record.
SOURCE = """\
libname o xport "{inputs}/src.xpt";
data o.src;
  length usubjid $20 dtc $40;
  do i = 1 to {n};
    usubjid = cats('SUBJ-', put(i, z7.));
    dtc = cats(put(mod(i,28)+1, z2.), '/',
      scan('JAN FEB MAR APR MAY JUN JUL AUG SEP OCT NOV DEC', mod(i,12)+1), '/',
      put(1950+mod(i,70), 4.), ' ', put(mod(i,24), z2.), ':', put(mod(i*7,60), z2.),
      ' ref', put(i, z7.));
    output;
  end;
run;
"""

# Every program ends with this step: its output must never exist after a stop.
AFTER = """
libname aft xport "after.xpt";
data aft.after; x = 1; run;
"""

HEAD = 'libname s xport "{inputs}/src.xpt";\nlibname res xport "result.xpt";\n'

# One program per class of allocation site. Each keeps its results in
# res.result so a run that went on after a failed allocation shows in its output.
CLASSES = {
    "prx_literal_match": """
data res.result;
  set s.src;
  length pat $60;
  pat = cats('/', substr(dtc, 1, 2), '\\/(\\w{3})\\/(\\d{4})/');
  p1 = prxmatch(pat, dtc);
  p2 = prxmatch('/(\\d\\d):(\\d\\d)/', dtc);
  keep usubjid p1 p2;
run;
""",
    "prx_id_match": """
data res.result;
  set s.src;
  retain rx;
  if _n_ = 1 then rx = prxparse('/^(\\d{1,2})\\/([A-Z]{3})\\/(\\d{4})/');
  p = prxmatch(rx, repeat(dtc, mod(_n_, 40)));
  keep usubjid p;
run;
""",
    "prxchange": """
data res.result;
  set s.src;
  length iso $200;
  iso = prxchange('s/^(\\d{1,2})\\/([A-Z]{3})\\/(\\d{4}).*/$3-$2-$1/', 1, repeat(dtc, mod(_n_, 4)));
  keep usubjid iso;
run;
""",
    "prxposn_after_match": """
data res.result;
  set s.src;
  length d m y $8;
  retain rx;
  if _n_ = 1 then rx = prxparse('/^(\\d{1,2})\\/([A-Z]{3})\\/(\\d{4})/');
  if prxmatch(rx, dtc) then do;
    d = prxposn(rx, 1, dtc); m = prxposn(rx, 2, dtc); y = prxposn(rx, 3, dtc);
  end;
  keep usubjid d m y;
run;
""",
    "prxparse": """
data res.result;
  set s.src;
  rx = prxparse(cats('/', substr(usubjid, 6), '|', compress(dtc, '/'), '/'));
  ok = (rx > 0);
  keep usubjid ok;
run;
""",
    "text_functions": """
data res.result;
  set s.src;
  length a b c $200;
  a = cats(upcase(dtc), '|', compress(usubjid, '-'));
  b = translate(substr(a, 1, 20), '-', '/');
  c = catx(' ', scan(dtc, 1, '/'), put(input(scan(dtc, 3, '/ '), 4.), z4.));
  keep usubjid a b c;
run;
""",
    "hash_add": """
data res.result;
  if 0 then set s.src;
  if _n_ = 1 then do;
    declare hash h();
    h.defineKey('usubjid');
    h.defineData('usubjid', 'dtc');
    h.defineDone();
  end;
  set s.src end=eof;
  rc = h.add();
  if eof then do;
    n = h.num_items;
    output;
  end;
  keep n;
run;
""",
    "proc_sort": """
data work.copy; set s.src; run;
proc sort data=work.copy out=work.sorted; by descending dtc usubjid; run;
data res.result; set work.sorted(obs=50); run;
""",
    "transport_read": """
data res.result;
  set s.src s.src s.src;
  keep usubjid;
run;
""",
    "transport_write": """
data res.result;
  set s.src;
  length pad $200;
  pad = repeat(dtc, 3);
run;
""",
    "deep_backtrack": """
data res.result;
  length txt r $20000;
  do i = 1 to 30;
    txt = repeat('x', 18000 + i) || put(i, z6.);
    r = prxchange('s/^(.*)(\\d)$/$2$1/', 1, txt);
    n = length(r);
    output;
  end;
  keep i n;
run;
""",
    "open_exist": """
data res.result;
  e = exist('s.src');
  id = open('s.src');
  n = attrn(id, 'nobs');
  rc = close(id);
run;
""",
}

# The PRX-heavy step of the 40-limit sweep: about 50 PRX calls per record.
PRX_HEAVY = """
data res.result;
  set s.src;
  length d $2 m $3 y $4 hh $2 mi $2 iso $19;
  retain rx bad 0;
  if _n_ = 1 then rx = prxparse('/(\\d\\d):(\\d\\d)/');
  if prxmatch('/^(\\d{1,2})\\/([A-Za-z]{3})\\/(\\d{4})/', dtc) then do;
    d = prxchange('s/^(\\d{1,2})\\/.*/$1/', 1, dtc);
    m = upcase(prxchange('s/^\\d{1,2}\\/([A-Za-z]{3})\\/.*/$1/', 1, dtc));
    y = prxchange('s/^\\d{1,2}\\/[A-Za-z]{3}\\/(\\d{4}).*/$1/', 1, dtc);
  end;
  if prxmatch(rx, dtc) then do; hh = prxposn(rx, 1, dtc); mi = prxposn(rx, 2, dtc); end;
  %macro many; %do k = 1 %to 44; if prxmatch("/ref0*&k.$/", dtc) then bad + 1; %end; %mend; %many
  mn = whichc(m, 'JAN','FEB','MAR','APR','MAY','JUN','JUL','AUG','SEP','OCT','NOV','DEC');
  iso = catx('-', y, put(mn, z2.), put(input(d, 2.), z2.)) || 'T' || cats(hh, ':', mi);
  keep usubjid iso bad;
run;
"""

# The memory check: a step that reads one distinct non-ISO date text per record
# through PRX and text functions must take no more memory than a step that only
# reads the same records, within MEMORY_BOUND_MB, at any number of records; and
# 20 such steps in a row no more than one.
MEMORY_BOUND_MB = 32

CONTROL = """
libname s xport "{inputs}/src{n}.xpt";
data _null_; set s.src; run;
"""

DATE_STEP = """
data _null_;
  set s.src end=eof;
  length d $2 m $3 y $4 hh $2 mi $2 iso $19 t $40 u $40;
  retain bad 0;
  t = strip(dtc);
  if prxmatch('/^(\\d{1,2})\\/([A-Za-z]{3})\\/(\\d{4})/', t) then do;
    d = prxchange('s/^(\\d{1,2})\\/.*/$1/', 1, t);
    m = upcase(prxchange('s/^\\d{1,2}\\/([A-Za-z]{3})\\/.*/$1/', 1, t));
    y = prxchange('s/^\\d{1,2}\\/[A-Za-z]{3}\\/(\\d{4}).*/$1/', 1, t);
  end;
  rx = prxparse('/(\\d\\d):(\\d\\d)/');
  if prxmatch(rx, t) then do; hh = prxposn(rx, 1, t); mi = prxposn(rx, 2, t); end;
  %many
  u = compress(translate(upcase(t), '-', '/'), ' ');
  mn = whichc(m, 'JAN','FEB','MAR','APR','MAY','JUN','JUL','AUG','SEP','OCT','NOV','DEC');
  iso = catx('-', y, put(mn, z2.), put(input(d, 2.), z2.)) || 'T' || cats(hh, ':', mi);
  if eof then put "last " iso= bad= u=;
run;
"""

MANY = '%macro many; %do k = 1 %to 40; if prxmatch("/ref0*&k.$/", t) then bad + 1; %end; %mend;\n'


HASH_STEP = """
data _null_;
  if 0 then set s.src;
  if _n_ = 1 then do;
    declare hash h();
    h.defineKey('usubjid');
    h.defineData('usubjid', 'dtc');
    h.defineDone();
  end;
  set s.src end=eof;
  rc = h.add();
  if eof then put "last " n=_n_;
run;
"""


def date_program(inputs, n, steps):
    return f'libname s xport "{inputs}/src{n}.xpt";\n' + MANY + DATE_STEP * steps


def memory_checks(binary, workdir, inputs):
    """Peak RSS of the date step against the control, in MB; failures listed."""
    rows, failures = [], []
    for n in (10_000, 100_000, 300_000):
        made = run(binary, workdir, SOURCE.replace("src.xpt", f"src{n}.xpt").format(inputs=inputs, n=n), CAP_MB)
        if made.rc != 0:
            raise SystemExit("could not make the input:\n" + made.log)
    for n, steps in ((10_000, 1), (100_000, 1), (300_000, 1), (10_000, 20)):
        ctl = run(binary, workdir, CONTROL.format(inputs=inputs, n=n), CAP_MB)
        got = run(binary, workdir, date_program(inputs, n, steps), CAP_MB)
        c, g = ctl.peak_kb // 1024, got.peak_kb // 1024
        rows.append((n, steps, c, g))
        if got.rc != 0 or got.log.count("last iso=") != steps:
            failures.append(f"memory: {steps} step(s) of {n} records failed (rc {got.rc})")
        elif g > c + MEMORY_BOUND_MB:
            failures.append(f"memory: {steps} step(s) of {n} records peaked at {g} MB, the control at {c} MB")
    # A finished step's hash objects are freed: 20 steps of a hash of every
    # record take no more than one, within the bound.
    hash1 = run(binary, workdir, f'libname s xport "{inputs}/src10000.xpt";\n' + HASH_STEP, CAP_MB)
    hash20 = run(binary, workdir, f'libname s xport "{inputs}/src10000.xpt";\n' + HASH_STEP * 20, CAP_MB)
    c, g = hash1.peak_kb // 1024, hash20.peak_kb // 1024
    rows.append(("hash", 20, c, g))
    if hash1.rc != 0 or hash20.rc != 0 or hash20.log.count("last n=") != 20:
        failures.append(f"memory: the hash steps failed (rc {hash1.rc}, {hash20.rc})")
    elif g > c + MEMORY_BOUND_MB:
        failures.append(f"memory: 20 hash steps peaked at {g} MB, one at {c} MB")
    return rows, failures


class Run:
    def __init__(self, rc, log, outputs, peak_kb):
        self.rc, self.log, self.outputs, self.peak_kb = rc, log, outputs, peak_kb


def run(binary, workdir, program, limit_mb):
    """Run `program` in a fresh directory under `limit_mb` of address space."""
    rundir = tempfile.mkdtemp(dir=workdir)
    with open(os.path.join(rundir, "program.sas"), "w") as f:
        f.write(program)
    limit = min(limit_mb, CAP_MB) * 1024 * 1024

    def pre():
        resource.setrlimit(resource.RLIMIT_AS, (limit, limit))

    p = subprocess.Popen(
        [binary, "--log", "run.log", "program.sas"], cwd=rundir, preexec_fn=pre,
        stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
    )
    err = p.stderr.read()
    _, status, ru = os.wait4(p.pid, 0)
    rc = os.waitstatus_to_exitcode(status)
    log_path = os.path.join(rundir, "run.log")
    log = open(log_path, "rb").read().decode(errors="replace") if os.path.exists(log_path) else ""
    log += err.decode(errors="replace")
    outputs = {}
    for name in sorted(os.listdir(rundir)):
        if name not in ("program.sas", "run.log"):
            with open(os.path.join(rundir, name), "rb") as f:
                outputs[name] = f.read()
    shutil.rmtree(rundir)
    return Run(rc, log, outputs, ru.ru_maxrss)


def is_oom_stop(r):
    lines = r.log.splitlines()
    return (
        r.rc == 2
        and lines
        and lines[-1] == OOM_LINE
        and r.log.count(OOM_LINE) == 1
        and "error: OutOfMemory" not in r.log
        and "after.xpt" not in r.outputs
    )


def same_as(r, ref):
    return r.rc == 0 and r.log == ref.log and r.outputs == ref.outputs


def load_floor(binary, workdir):
    """The smallest limit in MB at which the kernel can load the binary at all.

    Below it the process ends on a signal before any opensas code runs: the
    executable's own image does not fit the address space. No handler can turn
    that into a message, so the sweep starts here. A run at or above it that
    ends on a signal is still a failure."""
    lo, hi = 1, 8
    while run(binary, workdir, "", hi).rc < 0:
        lo, hi = hi, hi * 2
        if hi > CAP_MB:
            raise SystemExit("the binary does not start under the cap")
    while hi - lo > 1:
        mid = (lo + hi) // 2
        if run(binary, workdir, "", mid).rc < 0:
            lo = mid
        else:
            hi = mid
    return hi


def switch_point(binary, workdir, program, ref, floor):
    """The smallest limit in MB at which the program runs to the end."""
    lo, hi = floor, max(64, ref.peak_kb // 1024 * 4 + 160)
    while not same_as(run(binary, workdir, program, hi), ref):
        hi *= 2
        if hi > CAP_MB:
            raise SystemExit("no limit under the cap runs the program")
    while hi - lo > 1:
        mid = (lo + hi) // 2
        if run(binary, workdir, program, mid).rc == 0:
            hi = mid
        else:
            lo = mid
    return hi


def sweep(binary, workdir, name, program, limits, ref):
    stops = successes = 0
    bad = []
    for lim in limits:
        r = run(binary, workdir, program, lim)
        if same_as(r, ref):
            successes += 1
        elif is_oom_stop(r):
            stops += 1
        else:
            tail = "\n    ".join(r.log.splitlines()[-4:])
            bad.append(f"{name} at {lim} MB: rc {r.rc}, outputs {sorted(r.outputs)}\n    {tail}")
    return stops, successes, bad


def main():
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    binary = os.path.abspath(sys.argv[1])
    only = set(sys.argv[2:])  # names of checks to run; none given runs every one
    workdir = tempfile.mkdtemp(prefix="opensas-oom-")
    failures = []
    try:
        inputs = os.path.join(workdir, "inputs")
        os.mkdir(inputs)
        made = run(binary, workdir, SOURCE.format(inputs=inputs, n=40000), CAP_MB)
        if made.rc != 0:
            raise SystemExit("could not make the input:\n" + made.log)

        if not only or "cli" in only:
            # A program file that cannot be read runs nothing: exit 1, never 0.
            r = subprocess.run([binary, os.path.join(workdir, "no-such-program.sas")], capture_output=True, text=True)
            if r.returncode != 1 or "cannot read" not in r.stderr:
                failures.append(f"cli: an unreadable program file gave rc {r.returncode}")
            else:
                print("cli: an unreadable program file exits 1")

        if not only or "memory" in only:
            rows, bad = memory_checks(binary, workdir, inputs)
            failures += bad
            for n, steps, c, g in rows:
                if n == "hash":
                    print(f"memory hash of 10000 records x 20 steps: one step {c:5} MB  20 steps {g:5} MB")
                else:
                    print(f"memory {n:7} records x {steps:2} steps: control {c:5} MB  date step {g:5} MB")

        floor = load_floor(binary, workdir)
        print(f"load floor {floor} MB: below it the kernel cannot load the binary")
        programs = {k: HEAD.format(inputs=inputs) + v + AFTER for k, v in CLASSES.items()}
        programs["prx_heavy"] = HEAD.format(inputs=inputs) + PRX_HEAVY + AFTER
        for name, program in programs.items():
            if only and name not in only:
                continue
            ref = run(binary, workdir, program, CAP_MB)
            if ref.rc != 0 or "after.xpt" not in ref.outputs or "result.xpt" not in ref.outputs:
                failures.append(f"{name}: the unlimited run failed (rc {ref.rc})\n{ref.log}")
                continue
            sw = switch_point(binary, workdir, program, ref, floor)
            if name == "prx_heavy":
                # 40 limits below the switch point, one MB apart, then 8 above it.
                limits = list(range(max(floor, sw - 40), sw)) + list(range(sw, sw + 8))
            else:
                # The smallest limits the binary loads at too: a failure before
                # the program starts (the environment, the interpreter's stack)
                # is a stop as well.
                low = {floor, floor + 8, max(floor, 32)}
                limits = sorted({max(floor, sw - d) for d in (1, 2, 3, 5, 8, 13, 21, 34)} | low | {sw, sw + 1, sw + 4})
            stops, successes, bad = sweep(binary, workdir, name, program, limits, ref)
            failures += bad
            if stops == 0:
                failures.append(f"{name}: no limit stopped the run")
            print(f"{name:22} switch {sw:5} MB  limits {len(limits):3}  stops {stops:3}  exact {successes:3}  bad {len(bad)}")
    finally:
        shutil.rmtree(workdir)
    if failures:
        print("\nFAILED:\n" + "\n".join(failures))
        raise SystemExit(1)
    print("oom: every run was the unlimited run or the out-of-memory stop")


if __name__ == "__main__":
    main()
