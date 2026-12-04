/* A refused %XPT2LOC (D-038) ends the run: complete global statements after
   the last whole step (LIBNAME, TITLE) are not run either.
   The transport file (ALPHA, x=1, made-up data) is made here, so a call
   that ran would make WORK.ALPHA.
   expect-rc: 2 */
data alpha; x=1; run;
libname out xport "alpha.xpt";
proc copy in=work out=out; select alpha; run;
proc datasets lib=work kill nolist; quit;
filename tf "alpha.xpt";
data _null_; put "before"; run;
libname zz "."; title "t"; %let v=%xpt2loc(filespec=tf);
%put after;
