/* %XPT2LOC (D-038) queued by CALL EXECUTE is refused (exit 2) and ends
   the run, but the whole step queued before it in the same text still runs
   ("queued step"); the unfinished step after it does not ("unfinished").
   The transport file (ALPHA, x=1, made-up data) is made here, so a call
   that ran would make WORK.ALPHA.
   expect-rc: 2 */
data alpha; x=1; run;
libname out xport "alpha.xpt";
proc copy in=work out=out; select alpha; run;
proc datasets lib=work kill nolist; quit;
filename tf "alpha.xpt";
data _null_; put "before"; run;
data _null_;
  call execute("data _null_; put 'queued step'; run; data _null_; put 'unfinished'; %nrstr(%xpt2loc(filespec=tf))");
run;
%put after;
data _null_; put "alpha=%sysfunc(exist(work.alpha))"; run;
