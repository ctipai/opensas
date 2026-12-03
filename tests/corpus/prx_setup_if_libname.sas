/* The run expands the program once to find its LIBNAMEs and preload their
   inputs, then again to run it. Both passes must expand alike: a PRXPARSE id
   made in open code must match in the first pass as in the second, or the
   first pass takes the other %IF branch and binds the wrong file.
   Made-up data. */
%macro pick;
  %let rx = %sysfunc(prxparse(/^yes/));
  %if %sysfunc(prxmatch(&rx, yes please)) %then %do;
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
