/* As prx_setup_if_libname, with the %IF choosing a LIBNAME and the step
   that reads it, or another step. Made-up data. */
%let rx = %sysfunc(prxparse(/^yes/));
%macro pick;
  %if %sysfunc(prxmatch(&rx, yes please)) %then %do;
    libname s xport "tests/corpus/includes/pc_ae.xpt";
    data a;
      set s.ae;
    run;
  %end;
  %else %do;
    data a;
      usubjid = 'none';
    run;
  %end;
%mend;
%pick
proc print data=a noobs; run;
