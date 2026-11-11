import engine as E, pandas as pd, numpy as np, itertools, json, os
RES='/home/claude/fxresearch/results'+('_duka' if E.SRC=='duka' else '')
from multiprocessing import Pool
import sys
SYMS=sys.argv[1:] or ['AUDUSD','NZDUSD','GBPJPY','XAUUSD','US100','US30','GER40']; TFS=['H4','D1']
STRATS=[('A',{}),('B',{}),('C',{}),('D',{}),('D_roc',{'use_chop':False}),('D_chop',{'use_roc':False}),('E',{}),('F',{})]
os.makedirs(RES+'/trades',exist_ok=True)
def job(a):
    sym,tf=a; x=E.prep(sym,tf); rows=[]
    for name,p in STRATS:
        s=name.split('_')[0]
        t=E.run(sym,tf,s,p,x=x); t.to_csv(f'{RES}/trades/{sym}_{tf}_{name}.csv',index=False)
        m=E.metrics(t); m.update(sym=sym,tf=tf,strat=name,period='all'); rows.append(m)
        for per,ts in E.split(t,sym).items():
            m=E.metrics(ts); m.update(sym=sym,tf=tf,strat=name,period=per); rows.append(m)
    return rows
if __name__=='__main__':
    with Pool(8) as P: res=P.map(job,list(itertools.product(SYMS,TFS)))
    df=pd.DataFrame([r for rr in res for r in rr]); df.to_csv(RES+'/baseline_metrics'+('_'+'_'.join(sys.argv[1:]) if sys.argv[1:] else '')+'.csv',index=False)
    pv=df.pivot_table(index=['strat','sym','tf'],columns='period',values='avgR')[['train','valid','oos','all']]
    pf=df[df.period=='all'].set_index(['strat','sym','tf'])[['n','pf','netR','ddR','sharpe']]
    pd.set_option('display.width',250); pd.set_option('display.max_rows',300)
    print(pv.join(pf).round(3).to_string())
