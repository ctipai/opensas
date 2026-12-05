/* A refused %XPT2LOC (D-038) ends the run: the text not yet run when it is
   refused, here complete global statements (LIBNAME, TITLE), does not run.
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
