# Turn a short prompt into word features. Used both at run time and by tools/train.py, so the
# trained weights always see the same features.
def fold: ascii_downcase | explode | map(
    if . < 128 then . elif (. >= 224 and . <= 229) or (. >= 192 and . <= 197) then 97
    elif (. >= 232 and . <= 235) or (. >= 200 and . <= 203) then 101 elif (. >= 236 and . <= 239) or (. >= 204 and . <= 207) then 105
    elif (. >= 242 and . <= 246) or (. >= 210 and . <= 214) then 111 elif (. >= 249 and . <= 252) or (. >= 217 and . <= 220) then 117
    elif . == 231 or . == 199 then 99 elif . == 8217 then 39 else 32 end) | implode;
def features:
  fold as $t
  | ($t | gsub("[a-z0-9_./*-]*[a-z0-9_]\\.[a-z]{1,5}(?![a-z0-9.])"; " xfile ") | gsub("[0-9]+[a-z%]*"; " xnum ") | [scan("[a-z_]+")]) as $w
  | ($w + [ range(1; $w | length) as $i | $w[$i - 1] + " " + $w[$i] ]
     + (if $w[0] then ["^" + $w[0]] else [] end)
     + (if $t | test("\\?\\s*$") then ["?"] else [] end)
     + [ "len" + (($w | length) | if . < 5 then "0" elif . < 9 then "1" elif . < 16 then "2" elif . < 28 then "3" else "4" end) ]) | unique;

# Probability of each class for one prompt: softmax over the average weight of its known features.
def predict($model):
  [ features[] | $model.weights[.] // empty ] as $w
  | ([1, ($w | length)] | max | sqrt) as $n
  | [ range($model.classes | length) as $c | $model.bias[$c] + ([ $w[][$c] ] | add // 0) / $n ]
  | max as $m | map(. - $m | exp) | add as $s | [ .[] / $s ]
  | [ $model.classes, . ] | transpose | map({ class: .[0], p: .[1] }) | sort_by(-.p);
