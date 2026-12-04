/* D-037: INFILE RECFM=F without LRECL= is an opensas gap (SAS would take its
   default record length): exit 2 and no output.
   expect-rc: 2 */
data _null_;
  infile ".zig-cache/infile_recfm_gap.dat" recfm=f;
  input c $char5.;
  put c=;
run;
