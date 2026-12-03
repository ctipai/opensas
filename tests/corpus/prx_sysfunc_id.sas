/* An id %SYSFUNC(PRXPARSE) makes in open code was made by no step: it lives
   for the run, so every step can use it (D-031), as before. */
%let rx = %sysfunc(prxparse(/b(c)/));
data _null_;
  p = prxmatch(&rx, 'abc');
  g = prxposn(&rx, 1, 'abc');
  put 'first ' p= g=;
run;
data _null_;
  p = prxmatch(&rx, 'xbc');
  put 'second ' p=;
run;
