"""By-year / by-side for one variant-B version. Usage: python3 lhd_var_one.py DUKA SYMBOL smode sk rr trail usetp refresh"""
import sys
a = sys.argv; sm, sk, rr, trl, ut, rf = int(a[3]), float(a[4]), float(a[5]), a[6] == '1', a[7] == '1', a[8] == '1'
sys.argv = [a[0], a[1], '/tmp/claude-0/-home-claude/23cfed6d-abb7-5b37-a534-9b5b5a3065a0/scratchpad/one', a[2]]
exec(open('lhd_var.py').read().split('\nmid = ')[0].replace('@njit(cache=True)', '@njit'))
mid = (prevH + prevL) / 2
bL = prevH + 10 * PT; sL = prevL - 10 * PT
for name, okL, okS in (('EMA filter', emaOK & emaUp, emaOK & emaDn), ('no filter, same settings', emaOK, emaOK)):
    to, tc, R = sim(newday, dow, fri, bL, sL, prevA, mid, okL, okS, bo, bh, bl, bc, ao, ah, al, ac, sm, sk, rr, trl, ut, rf)
    s = pd.DataFrame({'R': R, 'yr': yr[tc], 'side': np.where(okL[to] & (ao[to] >= 0), 0, 0)})
    side = np.where(bh[to] * 0 == 0, 0, 0)
    # side from entry: long trades start at buy level hits -> recompute via sign of (exit-entry)/R not available; use okL/okS of the entry day
    longday = okL[to] & ~okS[to]; shortday = okS[to] & ~okL[to]
    print(f'\n{SYM} {name}: trades {len(R)}  PF {R[R>0].sum()/-R[R<=0].sum():.2f}  net {R.sum():.1f}R')
    print(pd.Series(R).groupby(yr[tc]).sum().round(1).to_frame('R').T.to_string())
    if name == 'EMA filter':
        print('long-only days R:', round(R[longday].sum(), 1), 'n', int(longday.sum()), '| short-only days R:', round(R[shortday].sum(), 1), 'n', int(shortday.sum()))
