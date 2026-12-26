import sys,glob
a,b=sys.argv[1:3]
for f in sorted(glob.glob(a+"-*.raw"),key=lambda x:int(x.split("-")[-1][:-4])):
    x=open(f,"rb").read(); y=open(f.replace(a,b,1),"rb").read()
    if x==y: print(f.split("-")[-1],"the same to the last bit"); continue
    n=sum(1 for i in range(0,len(x),97) if x[i]!=y[i]); m=max(abs(x[i]-y[i]) for i in range(0,len(x),97)); print(f.split("-")[-1],"differ: %.2f%% of points, by %d at most"%(n*97*100/len(x),m))
