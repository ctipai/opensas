/* %XPT2LOC (D-038) refused inside a statement ends the run, but the whole
   steps written before it still run: one ended by RUN;, one ended by the
   next DATA statement. The unfinished step the call stands in does not
   run (it would print "unfinished"). The transport file (ALPHA, x=1,
   made-up data) is made here, so a call that ran would make WORK.ALPHA.
   expect-rc: 2 */
data alpha; x=1; run;
libname out xport "alpha.xpt";
proc copy in=work out=out; select alpha; run;
proc datasets lib=work kill nolist; quit;
filename tf "alpha.xpt";
data _null_; put "before"; run;
data _null_; put "ran"; run; data _null_; put "ended by data"; data alpha; x=99; put "unfinished"; %str(%xpt2loc(filespec=tf)) data _null_; set alpha; put x=; run;
%put after;
data _null_; put "alpha=%sysfunc(exist(work.alpha))"; run;
