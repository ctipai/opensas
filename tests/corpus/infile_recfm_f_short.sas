/* D-037: under INFILE RECFM=F every record is LRECL= bytes long. A file
   whose length is no multiple of LRECL= is not a fixed-length file: the step
   stops with an ERROR and writes nothing, never a short last record. The
   first step reads the same made-up 15-byte file in 3 records of 5.
   expect-rc: 1 */
data _null_;
  file ".zig-cache/infile_recfm_f_short.dat";
  put 'abcdefghijklmn';
run;
data _null_;
  infile ".zig-cache/infile_recfm_f_short.dat" recfm=f lrecl=5;
  input c $char5.;
  put _n_ c $hex10.;
run;
data four;
  infile ".zig-cache/infile_recfm_f_short.dat" recfm=f lrecl=4;
  input c $char4.;
run;
proc print data=four; run;
