/* %XPT2LOC (D-038) after CALL EXECUTE text built at run time to hold % STR,
   which opensas refuses with its own ERROR (SAS would run the quoting there),
   under NOSYNTAXCHECK so that the step error does not skip the call. The run
   ends at the call: nothing after it runs. The transport file (ALPHA, x=1,
   made-up data) is made here, so a call that ran would make WORK.ALPHA.
   expect-rc: 2 */
data alpha; x=1; run;
libname out xport "alpha.xpt";
proc copy in=work out=out; select alpha; run;
proc datasets lib=work kill nolist; quit;
filename tf "alpha.xpt";
data _null_; put "before"; run;
options nosyntaxcheck;
data _null_; call execute(cats('%let v=%', 'str(a);')); run;
%xpt2loc(filespec=tf)
%put after;
data _null_; put "alpha=%sysfunc(exist(work.alpha))"; run;
