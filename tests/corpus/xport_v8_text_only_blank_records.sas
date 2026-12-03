/* D-037, version 8: the records of xport_text_only_blank_records.sas in a
   version 8 member with a 31-character name and an OBSV8 header whose count
   is zero, so the reader finds the records as it does in version 5: all 17
   records that the data must hold, blank ones included, and not the 3 closing
   blank records the padding could hold. Made-up data.
   expect-rc: 0 */
libname t xport "tests/corpus/includes/xpt_v8_text_blank.xpt";
proc contents data=t.text_only_member_with_long_name; run;
data _null_;
  set t.text_only_member_with_long_name nobs=n end=last;
  put _n_ a $hex8. +1 b $hex12.;
  if last then put n= _n_=;
run;
