# the app just as it ships, left alone, on the clock
. $L/app-run.sh
start A=1; b=$(date +%s); k=0; while [ $(($(date +%s) - b)) -lt 3600 ]; do sleep 50; k=$((k+1)); look real-$(printf %02d $k)-$((($(date +%s) - b) / 60))m; [ $((k % 3)) = 0 ] && save; done; logs 65 real; save
