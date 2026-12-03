/* D-037: of the documented INFILE record formats opensas reads F (with
   LRECL=) and V. RECFM=N is an opensas gap: exit 2 and no output.
   Its twin infile_recfm_f_no_lrecl.sas pins RECFM=F without LRECL=.
   expect-rc: 2 */
data _null_;
  infile ".zig-cache/infile_recfm_gap.dat" recfm=n;
  input c $char5.;
  put c=;
run;
