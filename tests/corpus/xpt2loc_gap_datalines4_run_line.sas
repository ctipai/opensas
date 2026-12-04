/* %XPT2LOC (D-038) after a RUN; line inside CARDS4 data is refused. The
   program is cut into chunks at that RUN; (a reader that does not know the
   data), so the text before the call ends inside data lines: a cut the
   reading cannot vouch for, after which no call is taken as written where
   a statement starts. The interpreter reports the cut data first.
   The transport file (ALPHA, x=1, made-up data) is made here, so a call
   that ran would make WORK.ALPHA.
   expect-rc: 2 */
data alpha; x=1; run;
libname out xport "alpha.xpt";
proc copy in=work out=out; select alpha; run;
proc datasets lib=work kill nolist; quit;
filename tf "alpha.xpt";
data _null_; put "before"; run;
data dl; input t $; cards4;
ab;;;;
run;
%xpt2loc(filespec=tf)
;;;;
run;
%put after;
data _null_; put "alpha=%sysfunc(exist(work.alpha))"; run;
