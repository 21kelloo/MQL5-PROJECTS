"""By-year R for single versions (reuses lhd_opt.py data + sim). Usage: python3 lhd_one.py DUKA SYMBOL smode sk rr trail usetp refresh"""
import sys
sm, sk, rr, trl, ut, rf = int(sys.argv[3]), float(sys.argv[4]), float(sys.argv[5]), sys.argv[6] == '1', sys.argv[7] == '1', sys.argv[8] == '1'
sys.argv = [sys.argv[0], sys.argv[1], '/tmp/claude-0/-home-claude/23cfed6d-abb7-5b37-a534-9b5b5a3065a0/scratchpad/one', sys.argv[2]]
src = open('lhd_opt.py').read().split('yr = t.year.values')[0]
exec(src.replace('@njit(cache=True)', '@njit'))
import pandas as pd
to, tc, R = sim(newday, dow, fri, refH, refL, refA, *A, 10 * PT, sm, sk, rr, trl, ut, rf)
s = pd.Series(R, index=t[tc]); print(SYM, sys.argv, 'trades', len(R)); print(s.groupby(s.index.year).agg(['count', 'sum']).round(1).T.to_string())
