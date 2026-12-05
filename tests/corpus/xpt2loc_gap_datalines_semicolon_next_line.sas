/* %XPT2LOC (D-038) after a DATALINES statement whose semicolon is on the
   next line is refused: the interpreter reads no data
   lines after it (what SAS reads is not confirmed by a source), a reading
   the run cannot vouch for.
   The transport file (ALPHA, x=1, made-up data) is made here, so a call
   that ran would make WORK.ALPHA.
   expect-rc: 2 */
data alpha; x=1; run;
libname out xport "alpha.xpt";
proc copy in=work out=out; select alpha; run;
proc datasets lib=work kill nolist; quit;
filename tf "alpha.xpt";
data _null_; put "before"; run;
data _null_; input x; put "read " x; datalines
;
1
;
%xpt2loc(filespec=tf)
%put after;
data _null_; put "alpha=%sysfunc(exist(work.alpha))"; run;
