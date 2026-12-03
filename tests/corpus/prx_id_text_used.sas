/* A pattern given as text uses up an id number (so PRXPARSE's ids are the
   numbers they always were), but that number names no pattern: using it is
   an ERROR that stops the step (D-031).
   expect-rc: 1 */
data _null_;
  p0 = prxmatch('/z/', 'xyz');
  rx = prxparse('/y/');
  p2 = prxmatch(rx, 'xyz');
  put p0= rx= p2=;
  p1 = prxmatch(1, 'xyz');
  put 'MUST NOT PRINT ' p1=;
run;
