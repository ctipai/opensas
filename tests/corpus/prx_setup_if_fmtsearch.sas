/* The two %IF branches differ only in the folder of the format catalog the
   run loads in its first pass: that pass must take the branch the second
   takes, or the format is not found. Made-up data. */
%let rx = %sysfunc(prxparse(/^yes/));
%macro pick;
  %if %sysfunc(prxmatch(&rx, yes please)) %then %do;
    libname lib "src/testdata";
  %end;
  %else %do;
    libname lib "src/no_such_folder";
  %end;
%mend;
%pick
options fmtsearch=(lib);
data _null_;
  x = 1;
  r = put(x, workshop.);
  put 'workshop: 1=[' r ']';
run;
