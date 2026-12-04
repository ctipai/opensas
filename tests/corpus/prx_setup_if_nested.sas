/* As prx_setup_if_libname, with the id made inside the %SYSFUNC that uses
   it: the first pass must find the same branch. Made-up data. */
%macro pick;
  %if %sysfunc(prxmatch(%sysfunc(prxparse(/a/)), abc)) %then %do;
    libname src xport "tests/corpus/includes/pc_ae.xpt";
  %end;
  %else %do;
    libname src xport "tests/corpus/includes/no_such_input.xpt";
  %end;
%mend;
%pick
data a;
  set src.ae;
run;
proc print data=a noobs; run;
