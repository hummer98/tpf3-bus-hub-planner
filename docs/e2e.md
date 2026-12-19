# 試験用の口の説明

MOD の内部の状態を外から読み、画面のボタンと同じ操作を送るための、開発用の命令の説明。遊ぶときには要らない。

命令は、別の MOD の Remote Probe（`hummer_remote_probe`）が `content/remote_probe_ext.lua` を読んだときだけ使える。Remote Probe が入っていなければ、そのファイルはだれにも読まれず、ウィンドウの側も何も書かない。送るのは Remote Probe に付いている `tf3ctl.py`。

```
python3 tf3ctl.py mod hummer_bus_hub_planner                                        # 命令の一覧
python3 tf3ctl.py mod hummer_bus_hub_planner state '{"town": 12345}' --read-only
python3 tf3ctl.py --owner <名前> mod hummer_bus_hub_planner open '{"town": 12345}'
```

命令の表の正は `content/gui/bus_hub_planner/e2e_proto.lua` の `proto.COMMANDS`（引数の検査と英語の説明もそこ）。

## しくみ

- Remote Probe は命令を GUI スクリプトの Lua の状態で走らせる。プランナーのウィンドウは react の Lua の状態にあり、直接は届かない。そこで、両方から読める GUI のセーブデータで受け渡す（`e2e_proto.lua`・`e2e_bridge.lua`・`e2e_dump.lua`）。
  - `hummer_bus_hub_planner.e2e.req`: 命令の側が書く依頼（新しい 10 件）。
  - `hummer_bus_hub_planner.e2e.rep`: ウィンドウの側が書く報告（新しい 10 件）と、ウィンドウが見せているもの。
  - `hummer_bus_hub_planner.e2e.ask` と `hummer_bus_hub_planner.e2e.dump`: 読むだけの命令の問い合わせ（1 件）と、その答え（1 回だけ書き、読んだら中身を消す。読まれなければ 30 秒で消す）。
- ウィンドウの側は、町ウィンドウかプランナーが開いている間、0.25 秒ごとに依頼を読み、ボタンや地図と同じ関数（`controls.lua`）で実行する。押せない状態なら何もせず `disabled: true` を返す。
- 変える命令を送ると、そのあと 10 分は、ウィンドウが状態を毎秒書く。読むだけの命令は、これを始めない。
- 5 秒以内にだれも依頼を取らなければエラー（町ウィンドウもプランナーも開いていない）。`state` と `linestops` は 2 秒で、セーブの計画とゲームの値だけで答える。
- `build`・`place`・`addconsist`・`replace` は、始まったところで `started: true` を返す。終わりは `state` の `busy` で見る。
- 答えが `queued: true` のときは、`result '{"seq": N}'` であとから読む。
- 問い合わせの枠は 1 つなので、読むだけの命令を同時に 2 つ打つと、片方がエラーになる。打ち直す。

## 命令

`*` は必須の引数。かっこの中は取れる値。停留所の id（`stop`・`onto`）は `state` の `stops[].id`（`"n3"`・`"g12345"`。ハブの行は `"hub"`）、`group` は `state` の `groups[].id`、`town`・`vehicle`・`edge`・`candidate` はゲームの entity。`lane` は両回りの右回り（`cw`）・左回り（`ccw`）、`k` は路線の番号（1、両回りの 2 本目は 2）。

### 読むだけ（`--read-only` で送れる）

| 命令 | 引数 | すること |
|---|---|---|
| `state` | `town` | 町の計画。`town` を省くと、開いているプランナーの町（どれも開いていなければ、計画のある町の一覧 `towns`） |
| `result` | `seq*` | 前の命令の報告を seq で読む（答えが `queued: true` だったとき） |
| `errors` | なし | 捕まえた失敗（新しい 50 件）と、ウィンドウを開く段の印 `marks`。UI が読み直される前のものも残る |
| `series` | `group`、`kind`、`limit`、`points` | 地図に描いた線と印（下から順）。`kind` は下の「series」 |
| `paths` | `group`、`k`、`points` | グループの路線ごとの経路: 停留所の順、区間の道・長さ・出どころ、道との結び付き |
| `reach` | `stop*` | 1 つの停留所の範囲に数えた建物と、数えた円 |
| `coverstat` | `bands`、`list`、`set`（plan・now）、`sort`（centre・far・cap・gap） | カバー率を 3 通り（建物の数・収容人数・住宅だけ）で数えた値と、届かない建物 |
| `linestops` | `group`、`town` | 作成済みの路線の、ゲームの停留所の並びと、計画の並びの比べ |
| `track` | なし | トラムの線路: 敷く道・敷いてある道・車庫からの道・折り返し |
| `occ` | `line` | 運行記録（ウィンドウが閉じていても読める）。`line` で 1 本の中身 |
| `trace` | `after`、`kind`、`n` | 操作と作成の記録（500 件まで）。`kind`（`,` 区切り）・`n`・`after` で絞る |
| `gamebarstate` | なし | 画面の下のバーのボタンの最後の 1 回（カメラの位置・選んだ町・したこと） |
| `jumpshow` | `kind`（line・vehicle・station）、`entity` | 路線・車両・停留所のウィンドウの「プランナーを開く」: `kind` と `entity` を両方渡すと、その entity にいまボタンを出すか（`now`）。描いたボタンの記録 `drawn`、最後の押下 `last`、下のボタンの帯の記録 `bar` はいつも返す。町ウィンドウかプランナーが開いている必要がある。下の「ウィンドウのボタン」 |
| `layoutrect` | なし | ウィンドウの部品の、描かれた四角と隙間 `gaps`・大きさ `windowSize`・一覧のスクロール |
| `maprect` | なし | 地図の四角と、地図の大きさに対する倍率 |
| `fillstate` | なし | 範囲の丸の設定と、最後に描いた丸（停留所・位置・直径・濃さ） |
| `calibstate` | なし | 較正の印（`calib`）の位置と四角 |
| `flowstate` | なし | 操作中のグループの線の明滅の設定と、最後に描いた中身 |
| `mousetrace` | `after` | 路線タブの一覧が受けたマウスとスクロールの記録 |
| `vanillaprobe` | なし | バニラの乗り場の選択の部品に、プランナーの Lua の状態から届くか（調べもの用） |

### 変える命令

プランナーの計画だけを変えるものと、ゲームを変えるもの（`place`・`build`・`addconsist`・`replace`・`setcolor`・`wpdeleteone`・`termset`・`termalt`・`laytrack`・`occfill`・`occpause`）がある。`open` も、ハブを通るループをハブから始まる並びにそろえるときに路線を書き換える。大事なセーブでは使わない。

| 命令 | 引数 | すること |
|---|---|---|
| `open` | `town*`、`parts`（window・list・map-empty・map・markers・all） | 町を指定してプランナーを開く。町ウィンドウかプランナーが開いている必要がある。`parts` は開発用 |
| `close` | なし | 閉じるボタン |
| `gamebar` | なし | 画面の下のバーのボタンを 1 回押す |
| `jump` | `kind*`（line・vehicle・station）、`entity*` | 路線・車両・停留所のウィンドウの「プランナーを開く」を 1 回押す（ボタンと同じ関数。そのウィンドウが開いていなくてよい）。町ウィンドウかプランナーが開いている必要がある（路線・車両・停留所のウィンドウだけでは届かない）。下の「ウィンドウのボタン」 |
| `dialogclose` | なし | 失敗のダイアログを閉じる |
| `tab` | `tab*`（stops・lines） | タブのクリック |
| `resize` | `dh`、`dw`、`off` | 開いたときより `dw`・`dh`（UI px）大きいウィンドウとして描く。`off` で戻す |
| `option` | `option*`（1・2・3） | 停留所タブの目標カバー率（1 = 60%、2 = 80%、3 = 95%） |
| `place` | なし | 「停留所を設置」 |
| `ranges` | `show`（on・off） | 範囲の表示のトグル |
| `exlocate` | `stop*` | 除外の一覧の「地図で見る」 |
| `hub` | `candidate`、`index` | ハブを選ぶ（地図の候補の entity か、一覧の何番目か） |
| `click` | `stop*` | 地図の停留所のクリック |
| `double` | `stop*` | 地図の停留所のダブルクリック（路線タブでは新しいグループ） |
| `menu` | `stop*`、`item`（join・leave・exclude・restore・newgroup・hub・close） | 地図の停留所の右クリック。`item` を付けると、メニューの項目を押す |
| `pick` | `x*`、`y*` | 地図の停留所でない所のクリック（近い路線のグループを選ぶ） |
| `hover` | `hub`（on・off）、`stop` | 地図の停留所にマウスを乗せる。`stop` なしは離す |
| `pan` | `dx`、`dy`、`mode`（shift・axis） | 地図のドラッグ（px） |
| `panbutton` | `button*`（right・left） | 地図を動かすマウスのボタン |
| `zoom` | `steps*` | 地図の拡大・縮小 |
| `current` | `group*` | 操作中のグループを替える |
| `mode` | `group*`、`mode*`（bus・tram） | バス・トラム |
| `kind` | `group*`、`kind*`（p2p・loop1・loop） | 往復・片回り・両回り |
| `kindhover` | `group*`、`on*`（on・off） | 「両回りループ」のボタンにマウスを乗せる |
| `nohub` | `group*`、`on`（on・off） | 「ハブに停車」のボタン |
| `segpress` | `group*`、`index*`、`segment*`（mode・kind） | 1 行目の切り替え（`mode`・`kind`）の、最後に描いたボタンを押す |
| `toggle` | `group*`、`list*`（stops・vehicles）、`lane`（cw・ccw） | 停留所・車両の一覧の開閉 |
| `move` | `delta*`（1・-1）、`group*`、`stop*` | 停留所を 1 つ前・後ろへ |
| `drop` | `group*`、`onto*`、`stop*` | 停留所の行を、別の行へドラッグする |
| `autoorder` | `group*` | 「おすすめの順に並べ直す」 |
| `rowhover` | `group*`、`stop` | 停留所の行にマウスを乗せる |
| `rowlocate` | `group*`、`stop*` | 停留所の行の「地図で見る」 |
| `setcolor` | `b*`、`g*`、`group*`、`r*` | グループの色。作成済みの路線の色は、その場で変わる |
| `route` | `group*`、`homes`（0・1・2・3）、`hub`（0・1・2・3）、`mode`（vanilla・bhp）、`track`（0・1・2・3）、`turn`（0・1・2・3） | 経路の「標準」（`vanilla`）・「カスタム」（`bhp`）と、重みの段（0〜3） |
| `veh` | `delta*`（1・-1）、`group*` | まだ路線の無いグループの台数 |
| `undo` | なし | もとに戻す |
| `redo` | なし | やり直す |
| `consist` | `key*`、`kind*`（bus・tram） | 買う編成を選ぶ（`state.consists` の `key`） |
| `build` | `skipFirst` | 「路線を作る」。始まると答え、終わりは `state.busy` で見る。`skipFirst` は試験用 |
| `buttonpress` | `button*`（add・replace・build）、`group`、`lane`（cw・ccw） | 路線タブのボタン（1 編成増やす・入れ替え・路線を作る）を、最後に描いたとおりに押す |
| `addconsist` | `group*`、`lane`（cw・ccw） | 「1 編成増やす」 |
| `replace` | `group*`、`confirm`、`lane`（cw・ccw） | 「入れ替え」。`confirm` なしはダイアログの中身を答えるだけ、`true` で入れ替える |
| `manager` | `group*`、`k` | 路線マネージャーを開く |
| `vehwindow` | `vehicle*` | 車両一覧の名前を押す（車両ウィンドウが開く） |
| `rectoggle` | `group*`、`k`、`lane`（cw・ccw） | 運行記録の欄の開閉 |
| `wprowhover` | `group*`、`index`、`stop` | 通過点の行にマウスを乗せる |
| `wpmenu` | `group*`、`index*`、`stop*` | 地図の通過点の印の右クリック |
| `wpdeleteone` | `group*`、`index*`、`stop*` | 通過点を 1 つ、ゲームの路線からその場で消す |
| `termopen` | `group*`、`stop*`、`visit`、`x`、`y` | 停留所の行の「ターミナルを選択」を開く |
| `termclose` | なし | 「ターミナルを選択」を閉じる |
| `termpick` | `item*` | 同じ停留所に 2 回止まるときのメニューの項目を選ぶ |
| `termset` | `group*`、`station*`、`stop*`、`terminal*`、`visit` | 優先の乗り場を替える（ゲームの路線が変わる） |
| `termalt` | `add*`、`group*`、`station*`、`stop*`、`terminal*`、`visit` | 代わりの乗り場を追加・削除する（ゲームの路線が変わる） |
| `laytrack` | `edge*` | 道 1 本にトラムの線路を敷く（試験用の地図だけ） |
| `platformchoice` | `choice*`（round・greedy） | 乗り場の選び方の切り替え（`round` が初期設定。試験用） |
| `occfill` | `n*`、`stops` | 運行記録に作り物の路線を `n` 本入れる（大きさの試験用。次の書き込みでセーブに入る） |
| `occpause` | `on*` | 運行記録の数えを止める・始める |
| `scrollto` | なし | 一覧を操作中のグループまでスクロールする |
| `scrollretry` | `retry*`（on・off） | 一覧のスクロールの呼び直しの切り替え |
| `layout` | `max`、`scroll`、`side`（cap・grow・fixed） | 右の列の高さの決め方の切り替え |
| `swatchchooser` | `chooser*`（on・off） | 色の選択を、前の四角に替える切り替え |
| `numberbadge` | `image*`（on・off） | 番号の札を、ただの四角に替える切り替え |
| `fill` | `alpha`、`chart`、`force`、`image`、`measure`、`mode`、`only`、`order`、`overflow` | 範囲の丸の描き方の切り替え |
| `flow` | `groups`、`high`、`length`、`low`、`mode`、`period`、`shape`、`width` | 操作中のグループの線の明滅の切り替え |
| `calib` | `show`（on・off） | 地図の四隅と真ん中に較正の印を出す |

答えの形:

```json
{"ok": true, "mod": "hummer_bus_hub_planner", "command": "click", "tag": "changes",
 "result": {"seq": 1764200000001, "command": "click", "changed": true, "message": "...", "busy": false}}
```

`changed`（ウィンドウの中身が変わったか）、`disabled`（押せない状態だった）、`started`（時間のかかる処理を始めた）、`busy`、`message`。エラーは `{"ok": false, "error": "..."}`。

## 読む口の答え

### state

| 欄 | 中身 |
|---|---|
| `town`・`name`・`windowOpen`・`tab` | 町、この町のプランナーが開いているか、開いているタブ |
| `hub`・`hubPick` | ハブと、どう選んだか。ハブの `id` は停留所か駅の id |
| `option`・`options` | 目標カバー率の 3 案（停留所の数とカバー率） |
| `coverage` | タブの右の数 `{pct, hit, n, people, total, by}`。`by` は住人の数え方（`residents`・`capacity`） |
| `groups` | グループごとの形・種類・状態（`status`: new・built・changed）・停留所の順（`orderKind`）・路線・色・経路（`routeValue`）・警告（`lineNotes`・`buildBlock`） |
| `groups[].rows` | 停留所の一覧を開いているとき、最後に描いた行（`kind`: stop・hub・turn・order・waypoint） |
| `groups[].lineRows` | 路線の行（台数・間隔・乗車率と、ボタンを押せるか）。乗車率の欄は下の「lineRows の乗車率」 |
| `stops` | 停留所ごとの位置・範囲・グループ・除外・ゲームにあるか |
| `excluded`・`loose`・`unsorted`・`toPlace` | 除外した停留所、グループに入っていない停留所、まだ置いていない停留所 |
| `skipped` | グループにしなかった町の路線と、その理由 |
| `lines` | 路線ごとの車両・編成・乗車率・色 |
| `consists` | 買う編成の一覧と、選んでいるもの |
| `track`・`built`・`lastBuy` | 線路・最後の「路線を作る」・最後の購入のまとめ |
| `undo`・`redo` | 戻せる・やり直せる数 |
| `buttons`・`dialog`・`busy` | 下の大きなボタンの字と押せるか、失敗のダイアログ、処理の途中か |
| `recRead` | ウィンドウが最後に読んだ運行記録 |
| `aom` | 耐用年数を見せるか（仕様 11.67）。下の「耐用年数」 |
| `vehicleRows` | 開いている車両の一覧の、最後に描いた行（`"<グループ>:<k>"` ごと）。行の `reached`・`ageClass`・`ageTip` は下の「耐用年数」 |
| `jump` | 路線・車両・停留所のウィンドウの「プランナーを開く」の最後の押下（プランナーが開いているときだけ出る。閉じているときは `jumpshow` の `last` で読む）。下の「ウィンドウのボタン」 |

### lineRows の乗車率

路線の行には乗車率が 2 つある（仕様 11.66）。

| 欄 | 中身 |
|---|---|
| `occNow` | いま走っている車両の乗車率の平均（%）。車両のボタンのツールチップの頭の行の数。乗車率を読めた車両が 0 台なら無い（行も出ない）。`occ` は同じ値（前からの名前） |
| `vehText` | 車両のボタンの字（台数だけ） |
| `occRec` | 運行記録のボタンの数: その路線の記録の、区間ごとの平均（丸める前）を区間の間で同じ重みで平均して四捨五入した値。欄が値を出さないとき（まだ 1 周していない・停留所の並びが変わった・記録を読めない）は無い |
| `recText` | 運行記録のボタンの字（`53%`、`occRec` が無ければ `–`） |
| `recLaps` | 記録の回数（ツールチップの「直近 n 回」） |
| `recBlank` | 欄が値を出さない（`occRec` が無い） |
| `recOpen`・`rec` | 欄が開いているか、開いている欄の中身。作成済みの路線の行には車両 0 台でもボタンがあり、車両を売っても欄は閉じない |

`occRec` は、同じ `state` の `rec.legs[].pct`（区間ごとに丸めた値）から計算した平均と ±1 ずれることがある。`map.rowsDrawn` は路線ごとの `路線=間隔/台数:occNow/recText:recLaps`。

### 耐用年数

Age of Mobility（`hummer_age_of_mobility`）の経年劣化（設定 `vehicle_aging`）がオンのゲームだけ、耐用年数に達した車両の年数を赤にし、その路線の行にアイコンを出す（仕様 11.67）。

| 欄 | 中身 |
|---|---|
| `aom.state` | `on`（見せる）・`off`（Age of Mobility はあるが経年劣化がオフ）・`none`（Age of Mobility なし）。無い = まだ分からない（見せない） |
| `aom.source` | どこで読めたか: `params`（ウィンドウの側の `getModParams`）・`save`（GUI スクリプトがセーブデータ `hummer_bus_hub_planner.aom` に残した値） |
| `aom.raw` | 読んだ `vehicle_aging` の値（`1` オフ・`2` オン。鍵が無いときは無い = 初期設定のオン。1・2 以外の値はオンとして扱う）。`getModParams` の Age of Mobility の項目が空の表（鍵が 1 つも無い）なら、読めなかったものとしてセーブデータの値を使う |
| `aom.present`・`aom.aging` | Age of Mobility があるか、経年劣化がオンか |
| `aom.why` | `params` で読めなかった理由（例 `params: empty`） |
| `groups[].lineRows[].lifespanSlot` | 路線の行にアイコンの場所（18＋隙間 4）を取っているか。`aom.state` が `on` の間、全部の行で `true` |
| `groups[].lineRows[].lifespanReached` | その路線の、耐用年数に達した車両の台数（`on` の間だけ） |
| `groups[].lineRows[].lifespanIcon`・`lifespanTip` | アイコンを出しているか（台数が 1 以上）と、そのツールチップ |
| `groups[].lineRows[].lifespanVehicles` | 耐用年数に達した車両の entity の一覧（`on` で 1 台以上のときだけ） |
| `vehicleRows[...].rows[].reached` | その車両が耐用年数に達しているか（`on` の間だけ `true` になる） |
| `vehicleRows[...].rows[].ageClass` | 年数の字の class（達していれば `negative` を含む） |
| `vehicleRows[...].rows[].ageTip` | 年数のツールチップ（`Lifetime Reached`・`{total} of Lifetime ({age} Remaining)` の訳、または `Age` の訳） |
| `vehicleRows[...].rows[].purchase`・`lifespan` | 判定のもとにした購入の時刻と耐用年数（ゲームの ms。読めた車両だけ） |

例（`on`、右回りの路線に達した車両が 1 台）:

```
"aom": {"state": "on", "source": "save", "raw": 2, "present": true, "aging": true, "why": "params: ..."}
"lineRows": [{"k": 1, "lifespanSlot": true, "lifespanReached": 1, "lifespanIcon": true, "lifespanTip": "耐用年数に達した車両：1", "lifespanVehicles": [26591], ...},
             {"k": 2, "lifespanSlot": true, "lifespanReached": 0, "lifespanIcon": false, ...}]
"vehicleRows": {"3:1": {"rows": [{"age": "21 年", "reached": true, "ageClass": "bhp-text, negative, ...", "ageTip": "耐用期限に到達"}]}}
```

読めなかった車両（バニラの関数の失敗）は、年数を前の読み方の字のまま色なしで出し、`trace` に `log` の `vehlife`（台数 `n`、最初の 1 台 `first`）を残す。stdout には 1 回だけ `[BHP] warn vehicle lifespans not read, ...`。

### ウィンドウのボタン

バニラの路線・車両・停留所のウィンドウの「プランナーを開く」（仕様 11.68）。出すのは、プレイヤーの旅客のバス・トラムの路線で停車が全部同じ 1 つの町にあるもの、その路線の車両、町の中の道路の停留所・バスターミナルだけ（マップエディタでは出さない）。ボタンの id は `hummer_bus_hub_planner.jump_button.<kind>.<entity>`（`gui-size` で読む）。出すかは、ボタンが出たときと、そのあと 1 秒ごとに読み直し、答えが変わったときだけ描き直す（`trace` の `jump.shows` が 1 行）。ウィンドウが閉じたあとの読みは何もしない。

置き場所:

- **ウィンドウの下のボタンの帯**（バニラの「路線管理」・車両の「売却」など・駅の「設定」の帯）に、バニラのボタンの後ろに 1 つ足す。路線・駅は字つき（primary）、車両はアイコンだけで字はツールチップ（secondary）。路線・駅でも、帯の字つきのボタンと合わせて字の大で幅 400 を超える見積もりの言語（いまは ru の路線ウィンドウだけ）は secondary。ボタンの tag は `hummer_bus_hub_planner.jump.<kind>`。答えが「出さない」の間は、帯の中で何も描かない。
- **帯の無いウィンドウ**（道ばたの停留所の駅ウィンドウ、ほかの MOD がバニラの帯を置き換えているとき、帯の包みが入らなかったとき）は、これまでどおり通知のすぐ下（order 6）に 1 行。帯に足せたウィンドウでは、通知の下には出さない（二重にしない）。
- 帯は差し替えず包む（ほかの MOD の包みと重なる）。どのウィンドウの帯かは、同じウィンドウの描画の中で先に呼ばれる BHP のプラグインが帯に伝える。帯がプラグインのものかは、同じレシピの描画の中か・バニラのボタンの tag の種類（`entityWindow.line.`・`entityWindow.vehicle.`・`entityWindow.stationGroup.`）で確かめ、合わなければ足さない（町・産業などの帯には足さない）。

`jumpshow`・`jump` に答えるのは、町ウィンドウ（BHP のセクション）かプランナーだけ。路線・車両・停留所のウィンドウは答えない（ふつうのプレイで開いている間、命令を待つ読みを走らせないため）。e2e では、町ウィンドウかプランナーを開いてから送る。ボタンを描いたかの記録 `drawn` は、どちらから読んでも同じ。

`jumpshow` の答え:

| 欄 | 中身 |
|---|---|
| `now` | `kind`・`entity` を渡したときの判定: `show`、`town`（出すとき）、`line`（車両の路線）、`why`（出さない理由: `map editor`・`not the player's`・`cargo only`・`not buses or trams`・`stops in two towns`・`no stops`・`no line`・`a train station`・`no buses stop`・`no town`・`a stop's town: ...`・`failed: ...` など） |
| `drawn` | 描いたボタンごとの最後の読み（`kind`・`entity`・`show`・`town`・`line`・`why`・`reads` = 読んだ回数）。新しい 20 個、新しい順 |
| `last` | 最後の押下（`state.jump` と同じ中身。プランナーが閉じていても読める）。まだ押していなければ欄が無い |
| `bar` | 下のボタンの帯: `installed`（包みが入ったか）、`why`（入らなかった理由）、`calls`（帯の呼び出しを受けた回数）、`draws`（包みの描画の回数）、`missing`（路線・車両・駅の帯なのに、そのウィンドウのプラグインの知らせが無かった回数。産業ウィンドウの「設定」の帯は駅の帯と同じ tag なので、ここに数える）、`stepAside`（ほかの MOD が帯を置き換えていたので足さなかった回数）、`failed`（包みの中の失敗の回数）、`bars`（帯ごとの最後: `kind`・`entity`・`added`（足したか）・`where`（`primary`・`secondary`）・`why`（足さなかった理由）・`tags`（バニラのボタンの tag の一覧）・`recipe`（帯を呼んだウィンドウのレシピの名前。例 `LineWindowContent`・`VehicleWindow`・`StationGroupWindowContent`）・`calls`・`shown`（帯のボタンの最後の答え。まだ読んでいなければ欄が無い）。新しい 20 個、新しい順） |

押下（`jump` の答えの `jump`、`state.jump`、`trace` の `jump.press`）:

| 欄 | 中身 |
|---|---|
| `kind`・`entity`・`line` | 押したウィンドウの種類と entity、車両のときはその路線 |
| `via` | 押したボタン: `bar`（下の帯）・`title`（通知の下）。`jump` の命令では欄が無い |
| `town`・`from` | 開いた町、前にプランナーが開いていた町 |
| `action` | `open`（閉じていた）・`switch`（別の町で開いていた）・`refocus`（同じ町で開いていた。読み直さない）・`reload`（同じ町で開いていたが、プランナーが知らない路線・停留所だった。または路線の作成の途中 = `busy: true`）・`none`（いまボタンを出さないもの。`why`）・`failed` |
| `group`・`list`・`k` | 選んだグループ、開いた一覧（`vehicles`・`stops`。無ければ一覧は開かない）、路線の番号（両回りの 2 本目は 2） |
| `why` | 路線タブを開くだけにした理由（`the hub`・`in no group`・`not a stop of the plan`・`no group`・`no group: outside` など） |
| `missing` | 読み直しても見つからなかった。同じものをもう一度押しても読み直さない |

例:

```
python3 tf3ctl.py mod hummer_bus_hub_planner jumpshow '{"kind": "line", "entity": 26101}' --read-only
→ {"now": {"kind": "line", "entity": 26101, "show": true, "town": 4512}, "drawn": [...]}   （押す前: last は無い）
python3 tf3ctl.py mod hummer_bus_hub_planner jump '{"kind": "vehicle", "entity": 26590}'
→ {"changed": true, "jump": {"action": "open", "town": 4512, "line": 26101, "group": 1, "list": "vehicles", "k": 2, ...}}
python3 tf3ctl.py mod hummer_bus_hub_planner jumpshow --read-only
→ {"bar": {"installed": true, "calls": 3, "missing": 0, "bars": [{"kind": "line", "entity": 26101, "added": true, "where": "primary", "tags": ["entityWindow.line.manageLine"], "shown": true}, ...]}, ...}
```

`trace` には、帯の包みを入れたとき `jump.barinstall`（`installed`・`why`）、帯ごとの記録が変わったとき `jump.bar`（`kind`・`entity`・`added`・`where`・`why`・`tags`）が 1 行ずつ（同じ帯を描き直しただけでは書かない）。

### series

`entries` に、描いた線と印を下から順に返す（`order`・`kind`・`color`・`width`・`xy` と、種類ごとの持ち主）。`kind` は次のどれか:

`building`・`road`・`otherLine`・`route`・`stopRect`・`track`・`range`・`endBar`・`hover`・`stopNumber`・`marker`・`oneway`・`onewayEdge`

`road`・`building` は数が多いので、`kind` で名指ししたときか `points: true` のときだけ `entries` に入る（ほかは `counts` の数だけ）。`limit` の初期設定は 300。

### paths

`groups[].lines[]` に、`stops`（並ぶ順）・`length`（1 周の m）・`legs`。`legs[]` は `from`・`to`・`road`（道でつながるか）・`length`・`edges`（通る道）・`xy`・`source`（`vanilla`・`bus` = ゲームの探索、`bhp` = カスタムの重みの探索、`line` = ゲームの路線の乗り場と通過点から、`none`・`self` = 道が見つからない）。`platformChoice` は乗り場の選び方の記録で、`lenUnread`・`lenGuessed` は長さを読めなかった・見積もった区間の数。`points: false` で点を省く。

### trace

プランナーの操作（`ui.*`）、経路の探索（`ways.*`・`route.*`）、「路線を作る」の各段（`build.*`）、ゲームへの命令と答え（`cmd`・`cmd.done`）、警告（`log`・`warn.change`）の記録。

```
python3 tf3ctl.py mod hummer_bus_hub_planner trace '{"kind": "build,cmd", "n": 500}' --read-only
```

MOD の設定「操作と作成の記録をログに出力」をオンにすると、同じ記録がゲームのログ（stdout.txt）にも `[BHP] info trace ...`・`[BHP] debug trace ...` の行で出る。`[BHP] error`・`[BHP] warn` の行は、設定によらず出る（同じものは 1 回）。

### layoutrect

`rects`（画面の px）と `ui`（UI の px）に部品ごとの四角、`gaps` に隙間。`gaps.sideBottom` は右の列の下の端 − 左の列の下の端で、0 なら高さがそろっている。グループが 3 つ以上あるときに読む。`gaps.scrollRoom` は一覧をスクロールできる量、`row1` はグループの 1 行目の部品の幅と見積もり（部品の間の固定の分は 329 UI px）。

## ウィンドウが開かないとき（`errors` と `parts`）

`errors` の `errors[]` に失敗（場所・文・回数）、`marks[]` に開く段の印、`last` に最後に通った段が残る。`open` の `parts` で一部だけを描き、どこで失敗するかを絞る: `window`（枠だけ）→ `list`（右の一覧）→ `map-empty`（空の地図）→ `map`（線）→ `markers`（印）→ `all`（全部）。

レシピの根とウィンドウの中身は、レイアウト（BoxLayout・FloatingLayout）でなければならない。Component を根にすると、ゲームの側で失敗し、Lua の pcall では捕まらない。

## 台本の例

`docs/e2e_planner_basic.json` は、開く → 目標カバー率 → 設置 → タブ → グループ → Undo・Redo → 作成の順の台本。路線のまだ無い町と、試験用のセーブで使う。

## 停留所での折り返しを数える（`tools/turnback.py`）

`paths` の答えと、車両の `MOVE_PATH` の読みから、道ばたの停留所で折り返した車両を数える。入力の形はツールの頭の説明。合格は `turnbackN: 0` かつ `blockedN: 0`。

```
python3 tools/turnback.py --paths paths.json --veh veh_*.json --lanes lanes.json --streets streets.json
```

車線の向き（`--lanes`）は、次の eval で読む。`<道の entity>` に停留所の道を並べる:

```
python3 tf3ctl.py eval 'local C = api.type.ComponentType; local out = {}; for _, e in ipairs({<道の entity>, ...}) do local be = api.engine.getComponent(e, C.BASE_EDGE); local tn = api.engine.getComponent(e, C.TRANSPORT_NETWORK); if be and tn then local d = {}; for i = 1, #tn.edges do local c = tn.edges[i].conns; local a, b = c[1].entity, c[2].entity; local v = 0; if a == be.node0 or b == be.node1 then v = 1 elseif a == be.node1 or b == be.node0 then v = -1 end; d[tostring(i - 1)] = v end; out[tostring(e)] = d end end; return {laneDirs = out}' --depth 4 > lanes.json
```

## 本体の更新のたびに直す行

「ターミナルを選択」のボタンは、`content/gui/bus_hub_planner/terminal.lua` の `terminal.BUILDS` にある build でだけ出る。本体の build が上がったら、次の 2 つを確認してから、一覧に新しい build を追加する。一緒に、`e2e_proto.lua` の `termopen` の説明と、`tests/run.lua` の build の一覧のテストも直す。

1. `gui/line_vehicle_mgmt/line_manager_panel.tl` が、一覧にある build のものと同じ中身。
2. ボタンが読むほかのファイル（`gui/main/` の `react.lua`・`popover_react_util.tl`・`game_react_globals.tl`、`gui/line_vehicle_mgmt/` の `line_util.tl`・`line_react_util.tl`）も同じで、`manager_window.tl` の `iconPaths` が変わっていない。

違うときは、試験用のセーブで `termopen`・`termset`・`termclose` を通してから追加する。

## コードのコメントが「ゲームで未確認」としていること

- 通過点の `edgePos.param` が、道の node0 から node1 へ増えるという前提（`model.lua` の `ahead()`）。確認の手順: カスタムのバスの路線で、道の node1 から node0 へ向かう車線に通過点を 2 つ、走る向きで前・後の順に置いた路線と、後・前の順に置いた路線を作り、`paths` の区間の `edges` と、車両の `MOVE_PATH` を比べる。前・後の順は車線を 1 回、後・前の順は回り込んでもう 1 回通れば正しい。
- 地図の上に重ねた透明な層のマウスの通り方と、説明の札だけが付いた鉄道駅の印の上から右ドラッグを始められるか（`ui.lua`）。命令ではマウスを送れないので、手で操作して見る。
- `pan` の `mode: axis`（線を渡し直さず、Chart の軸だけを動かす）が、軸の外の線を切るか。
