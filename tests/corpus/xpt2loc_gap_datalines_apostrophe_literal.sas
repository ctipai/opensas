/* %XPT2LOC (D-038) inside a literal left open earlier is refused. A data
   line holds an apostrophe, which the macro processor and the chunker read
   as a literal; the interpreter reads the call inside the TITLE literal. The
   program text is read from its start, and data lines with a quote are a
   reading the run cannot vouch for: the call is refused.
   The transport file (ALPHA, x=1, made-up data) is made here, so a call
   that ran would make WORK.ALPHA.
   expect-rc: 2 */
data alpha; x=1; run;
libname out xport "alpha.xpt";
proc copy in=work out=out; select alpha; run;
proc datasets lib=work kill nolist; quit;
filename tf "alpha.xpt";
data _null_; put "before"; run;
data names; input n $; datalines;
O'Brien
;
run;
title 'x;
run;
%xpt2loc(filespec=tf)
%put after;
data _null_; put "alpha=%sysfunc(exist(work.alpha))"; run;
