/* A PRX call whose later argument compiles a new pattern given as text: past
   the cache's 256 texts that evicts an old one, and the outer call's pattern
   must still be the one it named. Each call resolves its pattern after its
   arguments are evaluated, and an eviction frees one unused entry. */
data _null_;
  length txt res $40;
  txt = 'ID7-aaa';
  do i = 1 to 2000;
    call prxchange('s/a/b/', -1, prxchange(cats('s/ID', i, '-/X/'), 1, txt), res);
    if i in (1, 7, 300, 2000) then put i= res=;
  end;
run;
