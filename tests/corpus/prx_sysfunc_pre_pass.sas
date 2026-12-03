/* The run expands the program once to set up and throws that text away,
   then expands it again to run it, so an open-code %SYSFUNC(PRXPARSE) runs
   twice. The first pass uses up an id number but keeps no pattern: only the
   id the program received is valid. The setup pass runs before any step and
   uses 1, the step's PRXPARSE gets 2 and the %LET receives 3: id 1 names no
   pattern, so using it is the ERROR, never a match. Made-up data.
   expect-rc: 1 */
data _null_;
  rx = prxparse('/s/');
  put 'step ' rx=;
run;
%let rx = %sysfunc(prxparse(/b(c)/));
%put received &rx;
data _null_;
  p = prxmatch(&rx, 'abc');
  put 'later ' p=;
run;
data _null_;
  p = prxmatch(&rx, 'xbc');
  put 'later again ' p=;
run;
data _null_;
  p = prxmatch(1, 'abc');
  put 'MUST NOT PRINT ' p=;
run;
