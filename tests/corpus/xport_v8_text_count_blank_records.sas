/* D-037: a version 8 member whose OBSV8 header states its count reads
   exactly that many records, closing blank ones included: the 20 records of
   xport_text_only_blank_records.sas with the count 20 stated, of which the
   last 9 are blank. Closing blank records are dropped only where no count
   is stated. Made-up data.
   expect-rc: 0 */
libname t xport "tests/corpus/includes/xpt_v8_text_count.xpt";
data _null_;
  set t.txt nobs=n end=last;
  put _n_ a $hex8. +1 b $hex12.;
  if last then put n= _n_=;
run;
