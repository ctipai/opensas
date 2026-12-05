/* %XPT2LOC (D-038) after a step error under NOSYNTAXCHECK: the run goes on
   past the error (D-024), and the call runs as a step would. Without it the
   call is skipped (xpt2loc_after_step_error.sas). The transport file
   (ALPHA, x=1, made-up data) is made here, and WORK.ALPHA is then made with
   x=2: the call replaces it with x=1.
   expect-rc: 1 */
options nosyntaxcheck;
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
