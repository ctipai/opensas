/* Once the text-pattern cache holds its 256 texts, a text that fails to
   compile takes the oldest text's place and is then dropped; valid texts
   and failed ones in turn after that keep the cache whole: every valid text
   still matches, and every failed one is the same "." each time.
   Made-up data. */
data _null_;
  length s $12;
  s = 'ak42b';
  n = 0;
  do i = 1 to 300;
    n + (prxmatch(cats('/k', i, '|k42/'), s) > 0);
  end;
  put 'valid ' n=;
  m = 0;
  bad = 0;
  do i = 1 to 300;
    bad + missing(prxmatch(cats('/(k', i, '/'), s));
    m + (prxmatch(cats('/z', i, '|k42/'), s) > 0);
  end;
  put 'after ' m= bad=;
  again = prxmatch('/k1|k42/', s);
  put again=;
run;
