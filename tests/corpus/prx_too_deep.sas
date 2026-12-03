/* A match that would recurse deeper than the interpreter's stack allows is an
   ERROR that stops the step, never a crash and never a "no match".
   expect-rc: 1 */
data _null_;
  length t $32767;
  t = repeat('a', 29999);
  p = prxmatch('/(a*)*b/', t);
  put 'MUST NOT PRINT ' p=;
run;
