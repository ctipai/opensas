/* A limit (D-038), older than %XPT2LOC: after the word RUN (or QUIT) where
   a statement starts, the text up to the next semicolon goes to the
   interpreter as that statement without being read for macro calls, so a
   call written after RUN with no semicolon is not resolved: the interpreter
   reports the % character, and the statement it ran into.
   The transport file (ALPHA, x=1, made-up data) is made here, so a call
   that ran would make WORK.ALPHA.
   expect-rc: 1 */
data alpha; x=1; run;
libname out xport "alpha.xpt";
proc copy in=work out=out; select alpha; run;
proc datasets lib=work kill nolist; quit;
filename tf "alpha.xpt";
data _null_; put "before"; run;
data _null_; put "in step"; run %xpt2loc(filespec=tf)
data _null_; put "alpha=%sysfunc(exist(work.alpha))"; run;
