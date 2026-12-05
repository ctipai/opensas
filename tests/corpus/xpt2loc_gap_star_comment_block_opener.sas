/* %XPT2LOC (D-038) after a `*` comment holding a comment opener (slash,
   star): the interpreter reads the comment raw to its first `;`; how SAS
   reads a comment opener (slash, star) there is not confirmed by a source.
   The run ends at the call: nothing after it runs. The transport file (ALPHA,
   x=1, made-up data) is made here, so a call that ran would make WORK.ALPHA.
   expect-rc: 2 */
data alpha; x=1; run;
libname out xport "alpha.xpt";
proc copy in=work out=out; select alpha; run;
proc datasets lib=work kill nolist; quit;
filename tf "alpha.xpt";
data _null_; put "before"; run;
data _null_; input s $40.;
* a /* b;
datalines4;
x */;
%xpt2loc(filespec=tf)
;;;;
run;
%put after;
data _null_; put "alpha=%sysfunc(exist(work.alpha))"; run;
