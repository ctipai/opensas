/* D-037: INFILE RECFM=V keeps the refusal every RECFM= had before D-037,
   exit 1 and no output. "INFILE Statement: UNIX": "If RECFM=V, then the
   value for the LRECL= option determines the maximum record length. Records
   that are longer than the specified length are truncated." opensas does
   not truncate, so it does not accept the option. Made-up data.
   expect-rc: 1 */
data _null_;
  file ".zig-cache/infile_recfm_v.dat";
  put "abcdefghij";
run;
data _null_;
  infile ".zig-cache/infile_recfm_v.dat" recfm=v lrecl=5;
  input c $char10.;
  put c=;
run;
