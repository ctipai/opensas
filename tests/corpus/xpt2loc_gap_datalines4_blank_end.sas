/* %XPT2LOC (D-038) after a line that is `;;;;` with a blank before it, inside
   DATALINES4 data lines: SAS ends the data only at `;;;;` in columns 1
   through 4 (SAS 9.4 Statements: Reference, DATALINES4), so the call is still
   data for SAS; the interpreter trims the line and ends the data there. The
   run ends at the call: nothing after it runs. The transport file (ALPHA,
   x=1, made-up data) is made here, so a call that ran would make WORK.ALPHA.
   expect-rc: 2 */
data alpha; x=1; run;
libname out xport "alpha.xpt";
proc copy in=work out=out; select alpha; run;
proc datasets lib=work kill nolist; quit;
filename tf "alpha.xpt";
data _null_; put "before"; run;
data _null_; input t $40.; datalines4;
 ;;;;
%xpt2loc(filespec=tf)
;;;;
run;
%put after;
data _null_; put "alpha=%sysfunc(exist(work.alpha))"; run;
