/* CALL PRXFREE given a pattern as text uses up an id number, as every PRX
   call given a text does, so the ids PRXPARSE returns stay the same. */
data _null_;
  call prxfree('/x/');
  rx = prxparse('/y/');
  p = prxmatch(rx, 'xyz');
  put rx= p=;
run;
