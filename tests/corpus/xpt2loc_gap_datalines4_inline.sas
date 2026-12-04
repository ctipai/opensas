/* %XPT2LOC (D-038) inside CARDS4 data is refused: the data end only at a
   line that starts with four semicolons, as the interpreter reads them, so
   a line holding four semicolons after other text is data and the call on
   the next line is too. The run ends at the call.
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
a;;;;
%xpt2loc(filespec=tf)
;;;;
run;
%put after;
data _null_; put "alpha=%sysfunc(exist(work.alpha))"; run;
