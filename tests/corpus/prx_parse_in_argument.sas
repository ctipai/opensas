/* PRXPARSE inside an argument of a call on another id: the id list grows
   while the call runs, and the match must be recorded on the pattern the
   first argument named, so PRXPOSN reads it. */
data _null_;
  length s $200 g $20;
  rx = prxparse('/(\d+)x/');
  do i = 1 to 6;
    call prxsubstr(rx, cats(repeat('ab', i*10), i*11, 'x', put(prxparse(cats('/q', i, '/')), 3.)), pos, len);
    g = prxposn(rx, 1);
    put i= pos= len= g=;
  end;
run;
