/* D-038: the XPORT engine reads version 5 only. TS-140 v8: "The header
   records for Version 8-style transport files are all different from their
   Version 6 counterparts in order to ensure that the files are rejected by
   the XPORT engine and recognized differently by the %XPT2LOC macro." Every
   path through the engine rejects a version 8 file (made-up data): SET and
   PROC CONTENTS stop with an ERROR naming the file, PROC COPY copies
   nothing (a leftover of an earlier run is
   removed first), OPEN gives 0 and EXIST 0, also for a directory library's .xpt
   member that is a version 8 file. A version 5 file reads as before.
   NOSYNTAXCHECK runs every step after the first ERROR.
   expect-rc: 1 */
options nosyntaxcheck;
libname v8 xport "tests/corpus/includes/xpt_v8_text_count.xpt";
libname v5 xport "tests/corpus/includes/xpt_v5_text_blank.xpt";
data a; set v8.txt; run;
proc contents data=v8.txt; run;
libname cp ".zig-cache/xport_v8_engine_rejects";
/* a copy a former run left is removed first, so the check below sees this
   run's PROC COPY only */
proc datasets lib=cp kill nolist; quit;
proc copy in=v8 out=cp; select txt; run;
data _null_; put "open=%sysfunc(open(v8.txt)) exist=%sysfunc(exist(v8.txt)) copied=%sysfunc(fileexist(.zig-cache/xport_v8_engine_rejects/txt.sas7bdat))"; run;
libname dir "tests/corpus/includes/xpt_v8_dir";
data b; set dir.txt; run;
data _null_; put "directory exist=%sysfunc(exist(dir.txt)) open=%sysfunc(open(dir.txt))"; run;
data _null_; set v5.txt nobs=n; if _n_ = 1 then put 'version 5 ' n=; run;
