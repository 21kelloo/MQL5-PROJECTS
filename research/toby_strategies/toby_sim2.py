import numpy as np, pandas as pd, toby as tb
def stoch(d,K,slow=3):
    H,L,C=d.high,d.low,d.close
    hh=H.rolling(K).max(); ll=L.rolling(K).min()
    num=(C-ll).rolling(slow).sum(); den=(hh-ll).rolling(slow).sum()
    return (num/den*100).values
def sim_bars(d,sig_fn,sl_pts,tp_pts,close_sig,cost,pt=0.00001,exit_fn=None):
    """generic: signals evaluated at bar i open from closed bars; long/short may coexist unless close_sig."""
    O,H,L,C=(d[c].values for c in ['open','high','low','close']); T=d.index
    pos={1:None,-1:None}; out=[]; ot=[]
    def close(dr,px,i):
        ep=pos[dr]['ep']; out.append((px-ep)*dr-cost); ot.append(T[i]); pos[dr]=None
    for i in range(3,len(C)):
        # exits by rule at open
        if exit_fn is not None:
            for dr in (1,-1):
                if pos[dr] is not None and exit_fn(i,dr): close(dr,O[i],i)
        sig=sig_fn(i)
        for dr in (1,-1):
            if sig==dr and pos[dr] is None:
                if close_sig and pos[-dr] is not None: close(-dr,O[i],i)
                ep=O[i]; pos[dr]={'ep':ep,'sl':ep-dr*sl_pts*pt if sl_pts else None,'tp':ep+dr*tp_pts*pt if tp_pts else None}
        # intrabar SL/TP (stop first)
        for dr in (1,-1):
            p=pos[dr]
            if p is None: continue
            if p['sl'] is not None and ((dr==1 and L[i]<=p['sl']) or (dr==-1 and H[i]>=p['sl'])): close(dr,p['sl'],i); continue
            if p['tp'] is not None and ((dr==1 and H[i]>=p['tp']) or (dr==-1 and L[i]<=p['tp'])): close(dr,p['tp'],i)
    return np.array(out)*10000, ot
def run_stoch(d,K=10,lvl=95,sl=0,tp=0,cs=True,cost=0.0003):
    m=stoch(d,K); lo=100-lvl
    def sig(i):
        if m[i-1]<=lo and m[i-2]>lo: return 1
        if m[i-1]>=lvl and m[i-2]<lvl: return -1
        return 0
    return sim_bars(d,sig,sl,tp,cs,cost)
def run_bb(d,per=21,dev=2.0,sl=100,tp=500,cost=0.0003):
    C=d.close; mid=C.rolling(per).mean(); sd=C.rolling(per).std(ddof=0)
    up=(mid+dev*sd).values; lo=(mid-dev*sd).values; md=mid.values; O=d.open.values
    def sig(i):   # bands of bar i-1 (shift 1), compared with price at bar i open
        if O[i]<=lo[i-1]: return 1
        if O[i]>=up[i-1]: return -1
        return 0
    def ex(i,dr):
        return (dr==1 and O[i]>md[i-1]) or (dr==-1 and O[i]+0.0002<md[i-1])
    return sim_bars(d,sig,sl,tp,False,cost,exit_fn=ex)
def run_maatr(d,ma=50,atrp=14,k=2.0,sl_atr=2.0,cost=0.0003):
    C=d.close; m=C.ewm(span=ma,adjust=False).mean().values
    tr=np.maximum(d.high-d.low,np.maximum((d.high-C.shift()).abs(),(d.low-C.shift()).abs()))
    a=tr.rolling(atrp).mean().values; O=d.open.values; H=d.high.values; L=d.low.values
    T=d.index; pos=0; out=[]; ot=[]
    for i in range(atrp+2,len(O)):
        if pos!=0:
            if (pos==1 and L[i]<=sl) or (pos==-1 and H[i]>=sl): out.append((sl-ep)*pos-cost); ot.append(T[i]); pos=0; continue
            if (pos==1 and H[i]>=m[i-1]) or (pos==-1 and L[i]<=m[i-1]): out.append((m[i-1]-ep)*pos-cost); ot.append(T[i]); pos=0; continue
        else:
            bl=m[i-1]-k*a[i-1]; sl_=m[i-1]+k*a[i-1]
            if L[i]<=bl: pos=1; ep=min(O[i],bl); sl=ep-sl_atr*a[i-1]
            elif H[i]>=sl_: pos=-1; ep=max(O[i],sl_); sl=ep+sl_atr*a[i-1]
    return np.array(out)*10000, ot
def rep(r,t,lab):
    if len(r)==0: print(lab,'no trades'); return
    s=tb.stats(r,t,lab,' pip')
    print('     pre-2012 %+.0f | 2012-21 %+.0f | 2022-23 %+.0f pips' % (s[:'2011'].sum(), s['2012':'2021'].sum(), s['2022':].sum()))
if __name__=='__main__':
    gc=tb.ld('forex/gbpcad/GBPCAD_H1.csv',True); eu=tb.ld('forex/eurusd/EURUSD_H1.csv',True)
    print('GBPCAD',gc.index[0],gc.index[-1])
    print('--- Stochastic (cost 3 pips GBPCAD, 1.2 EURUSD)')
    rep(*run_stoch(gc,10,95,0,0,True),'Stoch GBPCAD K10 lvl95 no SL, close opposite')
    rep(*run_stoch(gc,10,95,1000,0,True),'Stoch GBPCAD K10 lvl95 SL100p, close opp')
    rep(*run_stoch(gc,21,80,0,0,True),'Stoch GBPCAD K21 lvl80 (defaults) close opp')
    rep(*run_stoch(gc,10,90,0,0,True),'Stoch GBPCAD K10 lvl90 close opp')
    rep(*run_stoch(gc,15,95,0,0,True),'Stoch GBPCAD K15 lvl95 close opp')
    rep(*run_stoch(gc,5,95,0,0,True),'Stoch GBPCAD K5 lvl95 close opp')
    rep(*run_stoch(eu,10,95,0,0,True,cost=0.00012),'Stoch EURUSD K10 lvl95 close opp')
    print('--- Bollinger (GBPCAD)')
    rep(*run_bb(gc,21,2,100,500),'BB GBPCAD 21/2 SL10p TP50p, exit mid')
    rep(*run_bb(gc,21,2,500,500),'BB GBPCAD 21/2 SL50p TP50p, exit mid')
    rep(*run_bb(gc,21,2,1000,0),'BB GBPCAD 21/2 SL100p noTP, exit mid')
    rep(*run_bb(gc,21,2.5,500,0),'BB GBPCAD 21/2.5 SL50p, exit mid')
    print('--- MA+ATR pullback (generic, video incomplete)')
    for ma,k in [(50,2.0),(20,2.0),(50,3.0)]:
        rep(*run_maatr(gc,ma,14,k),f'MA{ma}+-{k}ATR GBPCAD exit at MA, SL 2ATR')
