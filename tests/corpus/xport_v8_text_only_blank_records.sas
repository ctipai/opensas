/* D-038, version 8: the records of xport_text_only_blank_records.sas in a
   version 8 member with a 31-character name and an OBSV8 header whose count
   is 0, as %LOC2XPT writes a member with no observation (`put(nobs,15.)`),
   read with %XPT2LOC. SAS's published source of the macro reads that count
   as 0 (it is not fifteen zeros), so `_n_=0` never stops the generated step
   and it reads every 10-byte record to the end of the file: 24 records, the
   blank ones too. Made-up data.
   expect-rc: 0 */
%xpt2loc(filespec='tests/corpus/includes/xpt_v8_text_blank.xpt')
proc contents data=text_only_member_with_long_name; run;
data _null_;
  set text_only_member_with_long_name nobs=n end=last;
  put _n_ a $hex8. +1 b $hex12.;
  if last then put n= _n_=;
run;
