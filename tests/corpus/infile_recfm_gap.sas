/* D-037: of the documented INFILE record formats opensas reads F (with
   LRECL=). RECFM=N is an opensas gap, also with LRECL=: exit 2 and no
   output. RECFM=V is refused (infile_recfm_v.sas).
   Its twin infile_recfm_f_no_lrecl.sas pins RECFM=F without LRECL=.
   expect-rc: 2 */
data _null_;
  infile ".zig-cache/infile_recfm_gap.dat" recfm=n lrecl=5;
  input c $char5.;
  put c=;
run;
