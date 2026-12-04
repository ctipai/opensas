/* D-037: INFILE RECFM=F LRECL=n reads records of exactly n bytes as they
   are: a LF, a CR or a CR LF inside the bytes is a byte of the record, never
   a record end. _INFILE_, $CHARn. and END= work on those records. The file
   (made-up text, 15 bytes with PUT's own closing line feed) is written first.
   expect-rc: 0 */
data _null_;
  file ".zig-cache/infile_recfm_f.dat";
  length t $14;
  t = 'ab' || '0A'x || 'cd' || '0D0A'x || 'e' || '0D'x || 'fghi';
  put t $char14.;
run;
data r;
  infile ".zig-cache/infile_recfm_f.dat" recfm=f lrecl=5 end=last;
  input c $char5.;
  whole = _infile_;
  e = last;
run;
data _null_;
  set r;
  put _n_ c $hex10. +1 whole $hex10. +1 e;
run;
