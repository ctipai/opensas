/* D-037: a transport member whose columns are all text keeps its all-blank
   records. The reader used to end the member at its first all-blank record,
   so every record after it was lost at exit 0 (here: all of them, since the
   first record is blank). The member (made-up data, a $4 and b $6, 10-byte
   records) holds 20 records: a blank one, r1, a blank one, r2, three blank
   ones, r3, three values holding LF, CR and CR LF, then 9 blank ones. Its
   data section is 240 bytes. TS-140 pads the last record with fewer than 80
   blanks, so the data is over 160 bytes: at least 17 records. The reader
   keeps those 17 and drops the 3 closing blank records that could be
   padding. (pyreadstat 1.3.6 and 1.3.8 drop all 9 closing blank records
   of 10-byte records: 11 records.)
   PROC CONTENTS and NOBS= agree with the read. Version 5 here; the version 8
   twin is xport_v8_text_only_blank_records.sas.
   expect-rc: 0 */
libname t xport "tests/corpus/includes/xpt_v5_text_blank.xpt";
proc contents data=t.txt; run;
data _null_;
  set t.txt nobs=n end=last;
  put _n_ a $hex8. +1 b $hex12.;
  if last then put n= _n_=;
run;
