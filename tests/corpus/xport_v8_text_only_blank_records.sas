/* D-038, version 8: the records of xport_text_only_blank_records.sas in a
   version 8 member with a 31-character name and an OBSV8 header whose count
   is zero, read with %XPT2LOC. SAS's published source of the macro counts
   floor(240 / 10) = 24 records and drops the all-blank ones inside the last
   80-byte record (records 17 to 24): 16 records, blank ones before that
   record kept. Made-up data.
   expect-rc: 0 */
%xpt2loc(filespec='tests/corpus/includes/xpt_v8_text_blank.xpt')
proc contents data=text_only_member_with_long_name; run;
data _null_;
  set text_only_member_with_long_name nobs=n end=last;
  put _n_ a $hex8. +1 b $hex12.;
  if last then put n= _n_=;
run;
