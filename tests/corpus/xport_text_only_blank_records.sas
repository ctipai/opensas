/* D-037: a transport member whose columns are all text reads its all-blank
   records before its last record with a value. The reader used to end the member
   at its first all-blank record, so every record after it was lost at exit 0
   (here: all of them, since the first record is blank). TS-140: "There is no
   special trailing record." The member (made-up data, a $4 and b $6,
   10-byte records) holds 20 records: a blank one, r1, a blank one, r2,
   three blank ones, r3, three values holding LF, CR and CR LF, then 9 blank
   ones. The reader reads the first 11, up to the last record with a value,
   and not the 9 closing blank records, which the reader before D-037 did not
   read either (what SAS's reader does with them is not established). pyreadstat 1.3.6 and 1.3.8 read the same 11.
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
