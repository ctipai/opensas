/* D-037: under INFILE RECFM=F every record is LRECL= bytes long. What SAS
   does with a short last record is not established, so opensas does not
   read one: a file whose length is no multiple of LRECL= is a gap (exit 2)
   and the step writes nothing. The first step reads the same made-up
   15-byte file in 3 records of 5.
   expect-rc: 2 */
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
