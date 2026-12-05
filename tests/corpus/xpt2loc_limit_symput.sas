/* A limit (D-038), older than %XPT2LOC: a call held in a macro variable's
   value (CALL SYMPUT) and written as &name where a statement starts is not
   run, though SAS would run it: the macro layer does not read such a value
   again for a macro call, and the interpreter reports the % character.
   The transport file (ALPHA, x=1, made-up data) is made here, so a call
   that ran would make WORK.ALPHA.
   expect-rc: 1 */
data alpha; x=1; run;
libname out xport "alpha.xpt";
proc copy in=work out=out; select alpha; run;
proc datasets lib=work kill nolist; quit;
filename tf "alpha.xpt";
data _null_; put "before"; run;
data _null_; call symput('cv', '%xpt2loc(filespec=tf)'); run;
&cv
data _null_; put "alpha=%sysfunc(exist(work.alpha))"; run;
