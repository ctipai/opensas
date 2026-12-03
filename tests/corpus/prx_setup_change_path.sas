/* The LIBNAME path is built by PRXCHANGE with an id made in open code: the
   first pass must build the same path as the second. Made-up data. */
%let rx = %sysfunc(prxparse(s/X/pc_ae/));
libname src xport "tests/corpus/includes/%sysfunc(prxchange(&rx, 1, X.xpt))";
data a;
  set src.ae;
run;
proc print data=a noobs; run;
