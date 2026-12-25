# Makes the pieces to be timed: the two parts that hang, with and without their loop over the pops.
import json,re,sys
d=json.load(open(sys.argv[1])); out={}
for n in ("push","burn"):
    s=d["fire_"+n]; i=re.search(r"    for \(int \w+ = 0; \w+ < 12;",s).start(); j=i; depth=0
    k=s.index("{",i); depth=1; e=k+1
    while depth: depth+= {"{":1,"}":-1}.get(s[e],0); e+=1
    out[n+"_asis"]=s.replace("fire_"+n,"fire_"+n+"_asis")
    out[n+"_none"]=(s[:i]+s[e:]).replace("fire_"+n,"fire_"+n+"_none")
json.dump(out,open(sys.argv[2],"w")); print(list(out))
