/* A refused %XPT2LOC (D-038) ends the run: the text not yet run when it is
   refused does not run, here complete PROC SQL statements of an unfinished
   step (SAS would run the SELECT at once and print it).
   The transport file (ALPHA, x=1, made-up data) is made here, so a call
   that ran would make WORK.ALPHA.
   expect-rc: 2 */
data alpha; x=1; run;
libname out xport "alpha.xpt";
proc copy in=work out=out; select alpha; run;
proc datasets lib=work kill nolist; quit;
filename tf "alpha.xpt";
data _null_; put "before"; run;
proc sql; select x from out.alpha; %let v=%xpt2loc(filespec=tf);
%put after;
