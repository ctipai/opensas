/* A PRX id is valid only in the step whose PRXPARSE gave it (D-031). The
   second step's id 1 names no pattern of that step: an ERROR stops it, never
   a "no match" 0 at exit 0.
   expect-rc: 1 */
data _null_;
  rx = prxparse('/b(c)/');
  p = prxmatch(rx, 'abc');
  put rx= p=;
run;
data _null_;
  p = prxmatch(1, 'abc');
  put 'MUST NOT PRINT ' p=;
run;
