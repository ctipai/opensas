/* A limit (D-038), older than %XPT2LOC: after data lines that hold a slash
   and a star, the macro processor reads a comment to the next star and
   slash, so a call written directly where a statement starts is not
   resolved, and the interpreter reports the % character. Nothing is read.
   The transport file (ALPHA, x=1, made-up data) is made here, so a call
   that ran would make WORK.ALPHA.
   expect-rc: 1 */
data alpha; x=1; run;
libname out xport "alpha.xpt";
proc copy in=work out=out; select alpha; run;
proc datasets lib=work kill nolist; quit;
filename tf "alpha.xpt";
data _null_; put "before"; run;
data names; input n $; datalines;
a/*b
;
run;
%xpt2loc(filespec=tf)
data _null_; put "alpha=%sysfunc(exist(work.alpha))"; run;
