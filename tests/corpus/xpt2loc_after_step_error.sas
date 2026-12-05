/* %XPT2LOC (D-038) after a step error: skipped as a step is (D-034). SAS's
   macro would generate DATA steps there, which D-034 skips after a step
   error, so the call reads nothing and writes or replaces no data set. The
   transport file (ALPHA, x=1, made-up data) is made here, and WORK.ALPHA is
   then made with x=2: a call that ran would replace it with x=1.
   expect-rc: 1 */
data alpha; x=1; run;
libname out xport "alpha.xpt";
proc copy in=work out=out; select alpha; run;
data alpha; x=2; run;
filename tf "alpha.xpt";
data q; set nosuch.nothere; run;
%xpt2loc(filespec=tf)
%put after: alpha=%sysfunc(exist(work.alpha));
%let d=%sysfunc(open(work.alpha));
%let r=%sysfunc(fetch(&d));
%put after: x=%sysfunc(getvarn(&d, 1));
%let r=%sysfunc(close(&d));
