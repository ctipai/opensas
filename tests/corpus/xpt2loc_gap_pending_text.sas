/* %XPT2LOC (D-038) after text that has not run yet: the step ended by RUN;
   ran, the step ended only by the next DATA statement and the unfinished one
   do not run. The run ends at the call: nothing after it runs. The transport
   file (ALPHA, x=1, made-up data) is made here, so a call that ran would make
   WORK.ALPHA.
   expect-rc: 2 */
data alpha; x=1; run;
libname out xport "alpha.xpt";
proc copy in=work out=out; select alpha; run;
proc datasets lib=work kill nolist; quit;
filename tf "alpha.xpt";
data _null_; put "before"; run;
data _null_; put "ran"; run; data _null_; put "ended by data"; data _null_; x=99; put "unfinished"; %let v=%xpt2loc(filespec=tf);
%put after;
data _null_; put "alpha=%sysfunc(exist(work.alpha))"; run;
