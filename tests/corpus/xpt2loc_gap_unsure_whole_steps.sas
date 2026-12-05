/* A refused %XPT2LOC (D-038) after text the reading cannot vouch for (data
   lines holding an apostrophe) runs no step that had not run already: the
   step ended by the next DATA statement before the call does not run.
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
/* ' */ run;
data _null_; put "ended by data"; data _null_; x=1;
%xpt2loc(filespec=tf)
%put after;
data _null_; put "alpha=%sysfunc(exist(work.alpha))"; run;
