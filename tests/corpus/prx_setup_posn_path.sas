/* The LIBNAME path's stem is a PRXPOSN capture, with the text given to
   PRXPOSN and, for the second, taken from the last PRXMATCH of the same id:
   the first pass must keep that last match as the second does.
   Made-up data. */
%let rx = %sysfunc(prxparse(/(pc_\w+)\.sas/));
libname one xport "tests/corpus/includes/%sysfunc(prxposn(&rx, 1, pc_ae.sas)).xpt";
%let m = %sysfunc(prxmatch(&rx, see pc_ae.sas));
libname two xport "tests/corpus/includes/%sysfunc(prxposn(&rx, 1)).xpt";
data a;
  set one.ae two.ae;
run;
proc print data=a noobs; run;
