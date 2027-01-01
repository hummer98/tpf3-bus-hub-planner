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
- `build`・`place`・`addconsist`・`replace` は、始まったところで `started: true` を返す。終わりは `state` の `busy` で見る。車庫が遠いと、買わずに確認が出て `busy` が終わる（`state` の `farDepot`。下の「遠い車庫の確認」）。車両が走っているグループのバスとトラムを替える `build` は、始まる前に確認が出て `asked: true` を返す（下の「バスとトラムの切り替え」）。
- 答えが `queued: true` のときは、`result '{"seq": N}'` であとから読む。
- 問い合わせの枠は 1 つなので、読むだけの命令を同時に 2 つ打つと、あとの命令がすぐ「another read (…) is in progress」のエラーで返る（先の命令はそのまま続く）。先の命令が終わってから打ち直す。終わらないまま 10 秒を過ぎた問い合わせ（途中で切れた命令）は、次の命令の邪魔をしない。

## 命令

`*` は必須の引数。かっこの中は取れる値。停留所の id（`stop`・`onto`）は `state` の `stops[].id`（`"n3"`・`"g12345"`。ハブの行は `"hub"`）、`group` は `state` の `groups[].id`、`town`・`vehicle`・`edge`・`candidate` はゲームの entity。`lane` は両回りの右回り（`cw`）・左回り（`ccw`）で、停留所の並びから見た実際の向き。`k` は路線の番号（1、両回りの 2 本目は 2）で、手で並べ替えたループでは 1 本目が左回りのこともある。

### 読むだけ（`--read-only` で送れる）

| 命令 | 引数 | すること |
|---|---|---|
| `state` | `town` | 町の計画。`town` を省くと、開いているプランナーの町（どれも開いていなければ、計画のある町の一覧 `towns`） |
| `result` | `seq*` | 前の命令の報告を seq で読む（答えが `queued: true` だったとき） |
| `errors` | なし | 捕まえた失敗（新しい 50 件）と、ウィンドウを開く段の印 `marks`。UI が読み直される前のものも残る |
| `series` | `group`、`kind`、`limit`、`points` | 地図に描いた線と印（下から順）。`kind` は下の「series」 |
| `paths` | `group`、`k`、`points` | グループの路線ごとの経路: 停留所の順、区間の道・長さ・出どころ、道との結び付き。`orderEval` は自動の順のループの決め方（`method`・`order`・`cost` ほか。往復と、手で並べた順・作成済みの順では無い）。`dir` は実際に回る向き（`cw`・`ccw`、ほぼ一直線で近い端から = `nearFirst`、それを費用で逆にした = `farFirst`）、`dirWhy` はその理由（`round`・`even`・`near`・`single`、費用で逆にした = `cost`）。片回りだけ `ways`: `asked`（設定などの決まりの向きの 1 周）・`back`（その逆の 1 周）・`unit`（カスタム = `s`、標準 = `m`）。`back` が 5 % を超えて小さいと逆に回る。選んだ向きの数は、その路線の区間の合計と同じ（カスタムは `legs[].cost.total`）。比べなかったときは `why` だけ: `single`（回り方が 1 つ）・`pending`（まだ調べていない）・`noSearch`（ゲームの経路の探索が使えない）・`bhpMiss`・`none`・`self`・`noLength`（経路か長さの無い区間がある）・`tooMany`・`tooManyAll`・`noRound`（乗り場の選び方がそろわない）・`error`（探索の失敗。`warn` 1 回）。`trace` の `route.order` にも同じ `ways` が出る |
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
| `mousetrace` | `after` | 路線タブの一覧が受けたマウスとスクロールの記録。部品 `part` は `card`（グループのセクション）・`head`・`srow`（停留所の行）・`vrow`（車両の行。`vehicle`・`k` つき）・`scroll`。`took` はその部品が受けたと返したか |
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
| `fardepot` | `ok*`（true・false） | 遠い車庫の確認に答える。`true` は「この車庫で購入」（車両を買う。終わりは `busy`）、`false` は「やめる」。答えに `changed`、`true` なら `started`。確認が出ていなければ `disabled` と `why`（`waiting` ほかのダイアログが閉じるのを待っている・`none` 確認が無い） |
| `fardepotshow` | `index*`（1 から） | 遠い車庫の確認の `index` 行目の「車庫を見る」を押す（ボタンと同じ関数）。ゲームのカメラがその車庫へ動く。確認は出たままで、何も買わない。答えに `changed`・`shownDepot`、動かなければ `why`（`none` 確認が無い・`waiting`・`noitem` その行が無い・`gone` 車庫がもう無い・`noplace` 位置が読めない・`error` カメラが受け付けない） |
| `tab` | `tab*`（stops・lines） | タブのクリック |
| `resize` | `dh`、`dw`、`off` | 開いたときより `dw`・`dh`（UI px）大きいウィンドウとして描く。`off` で戻す |
| `option` | `option*`（1・2・3） | 停留所タブの目標カバー率（1 = 60%、2 = 80%、3 = 95%） |
| `place` | なし | 停留所タブの下の大きなボタン（「停留所を設置」「停留所を移動」「停留所を削除」「停留所を反映」）。設置・移動・削除をまとめて送る |
| `ranges` | `show`（on・off） | 範囲の表示のトグル |
| `exlocate` | `stop*` | 除外の一覧の「地図で見る」 |
| `hub` | `candidate`、`index` | ハブを選ぶ（地図の候補の entity か、一覧の何番目か） |
| `click` | `stop*` | 地図の停留所のクリック。停留所タブでは、設置予定か、路線の停まらないゲームの停留所を掴む（掴めないときは `hand.note` に理由）。追加モード中と掴んでいる間は、その印の下の地図のクリックと同じ |
| `double` | `stop*` | 地図の停留所のダブルクリック（路線タブでは新しいグループ） |
| `menu` | `stop*`、`item`（join・share・leave・exclude・restore・erase・unerase・unmove・newgroup・hub・hubskip・hubcall・close） | 地図の停留所の右クリック。掴んでいる間はキャンセル。`item` を付けると、メニューの項目を押す。押せない項目は、理由の文を付けたエラーになる（restore = 同じ道にほかの停留所がある、erase = ハブ・路線が停まる・乗り場が別々の道、unerase・unmove = 元の道にほかの停留所がある）。削除・移動の印がある停留所の項目は、unerase か unmove だけ。`share` は「〜にも追加」（今いるグループから外さない）。`hubskip`・`hubcall` は、路線タブのハブだけの項目（「〜はハブに停車しない」「〜はハブに停車する」）で、選択中のグループに `nohub` の `on`・`off` と同じことをする。`close` はメニューの × で、`items` には出ない。読む口は下の「地図の右クリックのメニュー」 |
| `handmode` | `on*`（on・off） | 「停留所を追加」のトグル（追加モードの入り切り） |
| `handhold` | `stop*` | 停留所を掴む（印のクリックと同じ）。掴めないときは `changed: false` と `hand.note` |
| `handaim` | `x*`、`y*`（m） | 追加モード中か掴んでいる間に、マウスをその位置へ動かしたのと同じ。計画は変わらない |
| `handclick` | `x`、`y`（m。両方か、どちらも無し） | 地図の左クリック（決める）。`x`・`y` を付けると、先にそこを指す。設置できるかをゲームに聞くのは、このときの 1 回だけ |
| `handcancel` | なし | 何も無い所の右クリック。掴んでいればキャンセル、追加モードなら終了 |
| `erase` | `stop*` | メニューの「この停留所を削除」。設置予定はその場で消え、ゲームにある停留所は削除の印が付く（消えるのは `place`）。できないときは `changed: false` と `why`（`hub`・`line`（`lines` = 本数）・`unread` = 路線を読めない・`split` = 乗り場が別々の道・`building` = 建物の駅・`marked`・`moved` = もう印がある） |
| `unerase` | `stop*` | メニューの「削除をやめる」。元の道にほかの停留所があれば `changed: false` と `why: taken` |
| `unmove` | `stop*` | メニューの「移動をやめる」。断る理由は `unerase` と同じ |
| `pick` | `x*`、`y*` | 地図の停留所でない所のクリック（近い路線のグループを選ぶ） |
| `hover` | `hub`（on・off）、`stop` | 地図の停留所にマウスを乗せる。`stop` なしは離す |
| `pan` | `dx`、`dy`、`mode`（shift・axis） | 地図のドラッグ（px） |
| `panbutton` | `button*`（right・left） | 地図を動かすマウスのボタン |
| `zoom` | `steps*` | 地図の拡大・縮小 |
| `current` | `group*` | 操作中のグループを替える |
| `mode` | `group*`、`mode*`（bus・tram）、`switch`（true・false） | バス・トラム。車両が走っていても替わる（計画だけ）。答えは `changed` と、変わらなかった理由（`blocked: true`: トラム専用の停留所があるのでバスにできない）。`switch` を付けると、出ている切り替えの確認に答える（`answered`: 確認があったか） |
| `kind` | `group*`、`kind*`（p2p・loop1・loop） | 往復・片回り・両回り |
| `kindhover` | `group*`、`on*`（on・off） | 「両回りループ」のボタンにマウスを乗せる |
| `nohub` | `group*`、`on`（on・off） | 「ハブに停車」のボタン |
| `segpress` | `group*`、`index*`、`segment*`（mode・kind） | 1 行目の切り替え（`mode`・`kind`）の、最後に描いたボタンを押す |
| `toggle` | `group*`、`list*`（stops・vehicles）、`lane`（cw・ccw） | 停留所・車両の一覧の開閉 |
| `move` | `delta*`（1・-1）、`group*`、`stop*` | 停留所を 1 つ前・後ろへ |
| `drop` | `group*`、`onto*`、`stop*` | 停留所の行を、別の行へドラッグする |
| `autoorder` | `group*` | 「おすすめの順に並べ直す」 |
| `rowhover` | `group*`、`stop` | 停留所の行にマウスを乗せる |
| `rowlocate` | `group*`、`stop*`、`row` | 停留所の行の「地図で見る」。`row` は一覧の中の行の位置（`groups[].rows` の番号）。無ければ、その停留所の最初の行 |
| `setcolor` | `b*`、`g*`、`group*`、`r*` | グループの色。作成済みの路線の色は、その場で変わる |
| `groupname` | `group*`、`name*` | グループの名前（帯の入力欄に打って Enter と同じ）。空、または「グループ n」と同じ字で番号の名前に戻る。Undo の段にも「変更あり」にもならない。作成済みの路線の名前は変わらず、名前はセーブに路線ごとに残る。答えに `name`（画面の名前）と `customName` |
| `groupedit` | `on*`（on・off） | 帯の鉛筆（on: 選んでいるグループの入力欄を開く。路線タブだけ）と、入力欄の Esc（off: 名前は変えない）。答えに `nameEdit` |
| `route` | `group*`、`homes`（0・1・2・3）、`hub`（0・1・2・3）、`mode`（vanilla・bhp）、`track`（0・1・2・3）、`turn`（0・1・2・3） | 経路の「標準」（`vanilla`）・「カスタム」（`bhp`）と、重みの段（0〜3） |
| `veh` | `delta*`（1・-1）、`group*` | まだ路線の無いグループの台数 |
| `undo` | なし | もとに戻す |
| `redo` | なし | やり直す |
| `linesreread` | なし | 路線タブの「読み直す」（「路線が変更されています」の横）。ボタンが出ていなくても、町と路線を読み直す。作成前の変更と Undo の履歴は消える。作成・購入の途中は `disabled`。答えに `changed`、失敗のときは `why` |
| `consist` | `key*`、`kind*`（bus・tram） | 買う編成を選ぶ（`state.consists` の `key`。トラムの `pick` がある行は `pick` = `saved:<id>` か `once`） |
| `consistadd` | `kind*`（bus・tram） | バスの一覧の横の「＋」を押す（トラムには無く、`why: kind`）（ボタンと同じ関数）。開いている車両の購入ウィンドウを閉じ、数フレームあとに開く（`state.consistAdd.open` で見る）。答えに `changed` と、開かない理由 `why`（`nodepot`・`busy`・`farDepot`・`unread`・`error`）。下の「編成の追加」 |
| `consistgot` | `vehicle*` | 車庫にある購入したばかりの車両を、「＋」の購入ウィンドウから届いたのと同じように受け取らせる。**一覧に追加したあと、その車両を売る**（試験用の地図だけ）。下の「編成の追加」 |
| `consistwin` | `open`（on・off） | トラムの編成のウィンドウを開く（on。路線タブの下のボタンと同じ関数）・閉じる（off）。何も付けなければ on。答えに `changed` と `open` |
| `consistedit` | `what*`、`key`、`i`、`to`、`place`（before・after）、`col`、`text`、`yes`（on・off） | 開いているトラムの編成のウィンドウのボタンを押す（ボタンと同じ関数）。答えに `changed`・`why`・`open`。**`save` と `delete` はセーブの中の一覧を変える**（試験用の地図だけ）。下の「トラムの編成のウィンドウ」 |
| `settings` | `open`（on・off） | 「プランナーの設定」のウィンドウを開く（on。歯車のボタンと同じ関数）・閉じる（off）。何も付けなければ on。答えに `changed` と `open` |
| `setting` | `key*`（fardepot・grow・turn・all）、`value*` | プランナーの設定を 1 つ替える（ウィンドウのボタンと同じ関数。ウィンドウは開いていなくてよい）。**セーブに残る**（試験用の地図だけ）。`fardepot` は `1`・`2`・`5`（km）・`none`、`grow` は `loop1`・`p2p`、`turn` は `cw`・`ccw`。`all` と `default` で「初期設定に戻す」。値は文字列で書く。答えに `changed`・`values` と、替えられない理由 `why: busy`（作成・購入の途中、遠い車庫と切り替えの確認の間）。替えるたびに `trace` の `settings.change`（info）に 1 件（`key`・`from`・`to`・`by` = set か reset・`saved`） |
| `build` | `skipFirst`、`switch`（true・false） | 「路線を作る」。始まると答え、終わりは `state.busy` で見る。`skipFirst` は試験用。`switch` は、バスとトラムの切り替えの確認への答え（`true` は「切り替える」で、**車両を売る**。`false` は「やめる」）。確認が出ていればそれに、無ければこの命令で出た確認に答える。付けないと、確認が要るときは `asked: true` で止まる。切り替えられないグループがあると `refused: true`（理由は `state.message`） |
| `buttonpress` | `button*`（add・replace・build）、`group`、`lane`（cw・ccw） | 路線タブのボタン（1 編成増やす・入れ替え・路線を作る）を、最後に描いたとおりに押す |
| `addconsist` | `group*`、`lane`（cw・ccw） | 「1 編成増やす」 |
| `replace` | `group*`、`confirm`、`lane`（cw・ccw） | 「入れ替え」。`confirm` なしはダイアログの中身を答えるだけ、`true` で入れ替える |
| `manager` | `group*`、`k` | 路線マネージャーを開く |
| `vehwindow` | `vehicle*` | 車両一覧の名前を押す（車両ウィンドウが開く） |
| `rectoggle` | `group*`、`k`、`lane`（cw・ccw） | 運行記録の欄の開閉 |
| `wprowhover` | `group*`、`index`、`stop` | 通過点の行にマウスを乗せる |
| `wpmenu` | `group*`、`index*`、`stop*` | 地図の通過点の印の右クリック。押せる項目の無い印（計画中の通過点）では開かない |
| `wpdeleteone` | `group*`、`index*`、`stop*` | 通過点を 1 つ、ゲームの路線からその場で消す |
| `termopen` | `group*`、`stop*`、`visit`、`x`、`y` | 停留所の行の「ターミナルを選択」を開く |
| `termclose` | なし | 「ターミナルを選択」を閉じる |
| `vehmenu` | `vehicle*`、`item`（sell・replace・sendCurrent・sendLast）、`confirm`、`x`、`y` | 車両の行の右クリックのメニューを開く（行の右ボタンの押下と同じ）。`item` でその項目も押す（sell と送るはゲームが変わる。試験用のセーブだけ）。下の「車両の行の右クリックのメニュー」 |
| `vehmenuclose` | なし | 車両の行のメニューを閉じる |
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
| `hub`・`hubPick` | ハブと、どう選んだか。ハブの `id` は停留所か駅の id。`kind` は `cand`（ターミナル）か `stop`（停留所。設置予定のものもある）で、鉄道駅はハブにならない。`entity` は路線が停まる駅グループ（停留所が設置前なら無い）。トラム専用の停留所は候補に入らないので、ほかに停留所も駅も無い町では `hub` は無い。`hubPick.apart` は、道路につながっていないので候補から外した鉄道駅の id。`hubPick` は、開いたときかハブが無くなったときに自動で選んだ場合だけある。`rule` は 0 = 町のターミナル、1 = 鉄道駅から 200 m 以内の停留所（ゲームにあるもの、無ければ手で追加した設置予定のもの）、2 = 鉄道駅のそばの道に設置予定の停留所を 1 つ追加（`stop` がその id）、3 = 町の中心にいちばん近い停留所、`busStop` = 鉄道駅がハブだった前の版の計画で、その路線が使っていたターミナルか停留所。`from` は選んだきっかけ（`fresh`・`gone`・`hand`・`option`・`reopen`・`replan`・`open`・`streets`・`undo`・`redo`・`live`）で、前の版の計画の鉄道駅を替えたときは `rail`（`trace` に `hub.fromRail` の 1 行: `town`・`station`・`busStop`・`kind`・`hub`・`rule`）。`noStreet` は、鉄道駅のそばに停留所を置ける道が無かったとき `true` |
| `groups[].origin.pick` | 車両の無い路線をバス・トラムのどちらで読んだか（`mode`）と、その理由（`why`）。`tramonly` はトラム専用の停留所に停まるのでトラム。ほかは車庫からの経路で決めたもの（`nodepot`・`nonodes`・`noask`・`nopath`・`path`） |
| `option`・`options` | 目標カバー率の 3 案（停留所の数とカバー率） |
| `coverage` | タブの右の数 `{pct, hit, n, people, total, by}`。`by` は住人の数え方（`residents`・`capacity`） |
| `groups` | グループごとの形・種類・状態（`status`: new・built・changed）・停留所の順（`orderKind`）・路線・色・経路（`routeValue`）・警告（`lineNotes`・`buildBlock`） |
| `groups[].orderNo` | グループの並びの番号（セーブに残す、路線ごとの番号のうち、いちばん小さいもの）。グループはこの順に並ぶ。番号がまだ無いときは無い |
| `groups[].loopKind` | 停留所が足りる間はどのループか（`loop1`・`loop`）。停留所が 2 つ（ハブ込み）に減って `kind` が `p2p` に替わっている間も残り、作る前に 3 つ以上へ戻すとこのループに戻る。ループでなかったグループと、往復のまま作成した・往復を選んだグループには無い |
| `groups[].customName` | プレイヤーが付けた名前。画面と、新しく作る路線の名前に使う。付けていないときは無い（`groups[].name` はいつも番号の名前） |
| `orderStore` | セーブに残した並び（キー `hummer_bus_hub_planner.order`）を、ウィンドウが持っている形で `{lines, next, read}`。`lines` は路線の id（文字列）ごとの番号、`next` は次に振る番号、`read: false` はウィンドウを開いたときに読めなかった（そのときは id の順に並び、書かない）。開いたときに無くなった路線の行は掃除してある。番号の無いグループに振った番号は、開いたときに書く。`write` は最後の書き込み `{what, ok, put, why}`（`what` は `open`（開いたとき）か `build`（作ったあと）、`put` は開いたときに番号を振った路線の数、`why` は作ったあとに書かなかった理由 `unread`・`write failed`）。開いたときの書き込みが失敗すると（`ok: false`）、その回に振った番号はウィンドウからも外し（`lines` に無く、`groups[].orderNo` も無い）、次に開いたときにもう一度振る。開いたときに書くものが無かったときは、作るまで `write` が無い |
| `nameStore` | セーブに残した名前（キー `hummer_bus_hub_planner.names`）を、ウィンドウが持っている形で `{lines, read}`。`lines` は路線の id（文字列）ごとの名前。`read: false` はウィンドウを開いたときに読めなかった（そのときは、作成しても、名前の無いグループの行を消さない）。`write` は最後の書き込み `{what, ok, why}`（`what` は `name`・`build`） |
| `nameEdit` | 名前の入力欄を開いている間だけ `{group, text}`（`text` は打ってある字） |
| `groups[].rows` | 停留所の一覧を開いているとき、最後に描いた行（`kind`: stop・hub・turn・order・waypoint） |
| `groups[].lineRows` | 路線の行（台数・間隔・乗車率と、ボタンを押せるか）。乗車率の欄は下の「lineRows の乗車率」 |
| `stops` | 停留所ごとの位置・範囲・グループ・除外・ゲームにあるか |
| `stops[].tramOnly` | トラムだけが停まれる停留所（バニラの Underground Stop など）で `true`。ほかでは無い |
| `groups[].tramOnly` | グループにトラム専用の停留所があるか（`true`。無ければ無い）。手で除外した停留所も、ゲームの路線が停まっていれば数える |
| `groups[].busBlocked` | トラムのグループの「バス」を押せない理由。`tramonly`（トラム専用の停留所がある）。押せるときは無い |
| `excluded`・`loose`・`unsorted`・`toPlace` | 除外した停留所、グループに入っていない停留所、まだ置いていない停留所 |
| `stops[].hand`・`edge`・`param` | 手で追加・移動した設置予定（`true`）と、その道の id・道の上の割合（0〜1、`node0` から）。ほかの停留所では無い。設置すると無くなる |
| `stops[].erase` | 削除の印がある（`true`） |
| `stops[].from` | 移動の印がある停留所の、ゲームでの今の場所 `{entity, x, y, cx, cy}`。`stops[]` の `x`・`y` は移動先 |
| `hand` | 停留所を手で追加・移動する操作の状態。下の「停留所を手で追加・移動・削除する」 |
| `avoid` | 自動の案が避ける場所 `[{x, y}]`（除外した設置予定と、手で削除した設置予定の場所） |
| `skipped` | グループにしなかった町の路線と、その理由 |
| `lines` | 路線ごとの車両・編成・乗車率・色 |
| `consists` | 買う編成の一覧と、選んでいるもの。`bus.list[].added` は「＋」で追加した編成（走っている編成と同じなら、その行に付く）。`tram.list[].pick` は保存した編成（`saved:<id>`。`name` は付けた名前）と、保存せずに選んだ編成（`once`）で、`tram.chosen` にも同じ形で出る。`quietest` は、1 編成も走っていないときのいちばん静かな型。`<種類>.none` はその種類の旅客用の編成が 1 つも走っていない。`<種類>.current` は、選択中のグループが購入する方で、画面でハイライトされている（true。されていなければ欄が無い。グループのバス／トラムの選択で決まり、走っている車両にはよらない） |
| `consistWin` | トラムの編成のウィンドウ。下の「トラムの編成のウィンドウ」 |
| `consistAdd` | 「＋」で開いた車両の購入ウィンドウと、受け取った車両。下の「編成の追加」 |
| `settings` | プランナーの設定。`values` = 今の値（`fardepot`・`grow`・`turn`）、`defaults` = 初期設定、`stored` = セーブから読めたか（読めない・知らない形なら `false` で、上書きしない）、`window` = 設定のウィンドウが開いているか。プランナーが開いていなくても読める |
| `track`・`built`・`lastBuy` | 線路・最後の「路線を作る」・最後の購入のまとめ |
| `track` の命令の `groups.<グループ id>.depot.by`（`state` の `track` は本数だけ） | 車庫からの道が何で決まったか: `path`（ゲームの探索で、もう届いている。駅の通り抜けも）・`track`（読んだ道の線路で、もう届いている。このときゲームには聞かない）・`lay`（届かないので、`edges` の道に線路を敷く）。`path`・`track` の `edges` は、架線だけを足しうる道。どの車庫も届かないときは `depot` が無く `depotNoWay`。作るときと「1 編成増やす」の答えは、変わったときだけ `trace` の `log`（`key` が `depotway:<グループ id>`、`by`・`asks` = ゲームに聞いた回数）に 1 行 |
| `track` の命令の `groups.<グループ id>.waitHub` | トラム専用の停留所とまだ置いていないハブの間の区間があり、敷く道の数が決まっていない（カードは「–」） |
| `map.readAreas` | 道を読んだ円（1 つ目は町の円）: `r`（半径）と、足した円は何のためか（`hub`・`depot`・`stop` = トラム専用の停留所の停留所グループの id） |
| `groups[].path.tooFar`（`paths` の命令では `groups[].tooFar`） | 町から遠すぎて道を読んでいない、トラム専用の停留所の id（この停留所の区間の相手は `noRoad` に入らない） |
| `groups[].trackCut` | BHP が自前の経路で作った印（`routeMark`）のある、作成済みで変更の無いトラムのグループの、線路の切れた区間（無ければ欄が無い）。`legs[]` = `{k, i, from, to, line, stop, problem, streets}`（`k` = 路線の本目、`i` = `paths` の区間の番号、`from`・`to` = 停留所の id か `hub`、`stop` = その区間を出る停車の番号、`streets` = 赤に塗る道の id）。`problem` はゲームがその区間に返した問題（`noPath`・`noPathFromAlternative`・`noPathToAlternative`）か、`noTram`（車両が 1 台も無く、ゲームが問題を 1 つも返さない路線で、ゲームの TRAM の探索が経路を見つけていない区間。探索をまだ聞いていない区間と、台数が読めない路線・ゲームにもう無い路線を含むグループには出ない）。`streets` = 道の数、`fixable`・`why` = 「路線を作る」で直せるかと、直せない理由（`notSame`・`noNode`）、`inBuild` = 次の「路線を作る」の対象か（`toBuild.rebuild` に数える）。`noTram` の区間は、プランナーを開いたまま道や線路が変わっても、道を読み直すまで（開き直す・「路線を作る」を押すなど）変わらない |
| `groups[].routeUpdate` | 作成済みで変更の無い「カスタム」のグループで、いまの設定で計算した経路のほうが、路線が走る経路より良いとき: `lines[]` に `k`・`line`・`legs`（違う区間の番号）・`cost`（1 周の秒。`now` = いま走る経路、`calc` = 計算した経路）・`length`（1 周の m、同じ 2 つ）・`newTrack`（線路を敷く区間の数）。`toBuild.rebuild` に数える。無いときは `routeSame` |
| `groups[].routeSame` | 知らせない理由 `why`: `same`（同じ道）・`tie`（差が 0.1 % 以内）・`worse`（計算した経路のほうが高い）・`cut`（線路が切れている。作り直しは `trackCut` の側）・`unread`（読めない・道の図に無い区間がある。`legs[]` に `k`・`i`・`why`。停車や乗り場が読めないときは `i` が無い）・`tried`（作った直後もまだ違った。停車・設定・町の道が変わるか、プランナーを閉じるまで知らせない）。未作成・変更あり・「標準」のグループには、どちらの欄も無い |
| `undo`・`redo` | 戻せる・やり直せる数 |
| `lineWatch` | 開いている間にゲームの路線が変わったか。下の「路線の変更の読み直し」 |
| `goneWatch` | 開いている間にゲームで撤去された停留所。下の「撤去された停留所」 |
| `farDepot` | 遠い車庫の確認。無ければ欄が無い。下の「遠い車庫の確認」 |
| `switch` | 車両が走っているグループの、バスとトラムの切り替え。無ければ欄が無い。下の「バスとトラムの切り替え」 |
| `buttons`・`dialog`・`busy` | 下の大きなボタンの字と押せるか、失敗のダイアログ、処理の途中か |
| `recRead` | ウィンドウが最後に読んだ運行記録 |
| `aom` | 耐用期限を見せるか（仕様 11.67）。下の「耐用期限」 |
| `vehicleRows` | 開いている車両の一覧の、最後に描いた行（`"<グループ>:<k>"` ごと）。行の `reached`・`ageClass`・`ageTip` は下の「耐用期限」 |
| `vehMenu` | 車両の一覧の行で受けた右ボタンと、そのメニュー（下の「車両の行の右ボタン」「車両の行の右クリックのメニュー」）。一度も受けていなければ無い |
| `jump` | 路線・車両・停留所のウィンドウの「プランナーを開く」の最後の押下（プランナーが開いているときだけ出る。閉じているときは `jumpshow` の `last` で読む）。下の「ウィンドウのボタン」 |
| `mark` | 停留所・車両のウィンドウから開いたときに地を付けた行と、その行へのスクロール。下の「ウィンドウのボタン」の「押した行の印」 |


### 停留所を手で追加・移動・削除する

`handmode`・`handhold`・`handaim`・`handclick`・`handcancel`・`erase`・`unerase`・`unmove` の答えと `state` の `hand`。マウスと同じ関数を通る。`tf3ctl` の `pointer` で動かしたときも、ここで読める。

| 欄 | 中身 |
|---|---|
| `mode`・`adding`・`held` | `add`（追加モード）・`hold`（掴んでいる）・無し、追加モードか、掴んでいる停留所の id |
| `canAdd` | 「停留所を追加」を押せるか |
| `ghost` | 仮の停留所 `{edge, param, x, y, why, msg, cap, visit, newCap, newVisit}`。`why` は決まらない理由（`taken` = この道には停留所がある・`near` = ほかの停留所に近い・`street` = この道には設置できない・`nostreet` = クリックしたときには道が無くなっていた・`game` = ゲームが断った。`msg` はゲームの文）。`cap`・`visit` は範囲内の住人と、店・職場の人数、`newCap`・`newVisit` は新しく届く分。`why` があるときは人数は無い（クリックのときに断られたものは残る）。近くに道が無ければ `ghost` は無い |
| `last` | 最後のクリックの結果 `{ok, what, stop, edge, param, x, y, msg}`。`what` は `added`・`moved`・`same`（動かさずに決めた）か、決まらなかった理由（`ghost.why` と同じものと、`nostreet` = 近くに道が無い、または無くなった） |
| `aimMs`・`drawMs`・`draws` | 最後の計算と、仮の停留所の層の描画にかかった ms、その層を描いた回数。`map.draws`（地図の全部）は、マウスが動いても増えない |
| `drawn` | 最後に描いた仮の停留所 `{px, py, why, disc, rects, text, label}`（地図の px。`disc` は丸の大きさ、`text` は札の字） |
| `guide`・`toggle` | 地図の上の操作ガイド `{texts, rows, width, room}` と、「停留所を追加」のトグル `{on, enabled}` |
| `note` | 最後にクリックした停留所を掴めなかった理由 `{stop, why, lines}`（`line`・`unread`・`hub`・`building`・`split`・`marked`・`excluded`）。次の操作で消える |
| `lost` | 道が無くなって取り消した予定の数 `{n, from}`（次の操作で消える） |
| `counts` | 「配置の案」の数 `{have, add, move, delete, total}`（`total` = `have` + `add` + `move`）。設置済みの停留所の移動は `move` だけに数え、`add`・`delete` には入れない。`map.toPlaceCount` は `add` と同じ数。下のボタンの字は `state` の `buttons.place` |
| `marksOff` | 開いたとき、停留所の場所が変わっていて外した削除・移動の印の数（次の操作か開き直しで消える） |
| `placeResult` | 最後の `place` の結果 `{placed, deleted, moved, left, hubPlaced, reason, failed}`。`failed` はできなかった停留所 `[{id, name, op, why, lines}]`（`op` は `delete`・`move`・`place`）で、残りは続ける。`left` は、別の道へ移動して新しいほうは建ったが、元の停留所が残ったもの `[{id, name, why, entity}]` |

1 回の追加を試す順: `tab stops` → `handmode on` → `handaim x y`（`hand.ghost` を読む）→ `handclick` → `handcancel` → `place`。設置した位置は `state` の `stops[]` の `cx`・`cy` と、`trace` の `stop.place`（`edge`・`param`・`newEdge`）で読める。

削除と移動を試す順: `tab stops` → `erase stop`、または `handhold stop` → `handaim x y` → `handclick` → `state` で `stops[].erase`・`from` を見る → `place` → `hand.placeResult`。`place` は削除・移動・追加の順に送り、削除と移動の直前に、その停留所に停まる路線を読み直す。印を付けたときの場所（乗り場の中心）から 5 m より離れていれば、何も送らず `why: elsewhere` で伝え、印を外して、ゲームの今の場所の停留所として計画に残す（移動なら、新しいほうも建てない）。番号がもうゲームに無いときは、済んだものとして数える。場所を読めないときは `why: unread`。`why: error` は、ゲームの API が例外を出したもの（残りは続く）。

ゲームで確認が要ること（どれも、道の区間を外し、停留所だけを除いて同じ道を敷き直す提案。前後で比べる）:

- 線路のある道・架線のある道・並木のある道・車両が走っている道で、道の種類、車線、線路、架線、並木、交差点のつなぎが同じ。
- となりの停留所と、ほかの路線の停車・経路の問題が同じ。
- 同じ道の中の移動で、停留所の名前が残る。別の道への移動で、新しい停留所に元の名前が付き、元の停留所が消える。
- `place` のあと `option` を送っても、削除した停留所の近く（30 m）に設置予定が出ない。

### 車両の行の右ボタン

開いている車両の一覧の行は、右ボタンの `Pressed`・`Released`・`Clicked` を受ける（受けたと返す）。`Pressed` でメニューを開く（下の「車両の行の右クリックのメニュー」）。開くだけでは、計画・Undo・操作中のグループ・行の印は変えない。右ボタン以外（左ボタン・ホイール・マウスの移動）は受けず、今までどおりグループのセクションとボタンに届く。

| 読む口 | 中身 |
|---|---|
| `mousetrace` の `part: "vrow"` | 車両の行が受けた出来事 1 つずつ: `vehicle`（車両の entity）・`group`・`k`（路線の行の番号、路線の無いグループは 0）・`type`・`button`・`took`（右ボタンの 3 つは `true`）・`x`・`y`・`seq`・`at`。`Moved`・`Entered`・`Exited` は数だけ（`counts.vrow`） |
| `state` の `vehMenu.n` | 受けた右ボタンの出来事の数 |
| `state` の `vehMenu.last` | 最後に受けた右ボタンの出来事: `vehicle`・`group`・`k`・`type`・`seq`（`mousetrace` の `seq`）・`at`（壁時計の秒） |
| `state` の `vehMenu.lastPress` | 最後の右ボタンの `Pressed`: `vehicle`・`group`・`k`・`x`・`y`（画面の座標、ゲームが渡した値）・`seq`・`at` |

### 地図の右クリックのメニュー

停留所（`menu`、路線タブと停留所タブ）と通過点の印（`wpmenu`）のメニュー。同時に開くのは 1 つ。項目が 1 つも無いと開かない。メニューの外の地図のクリックと × で閉じる（メニューの上の、項目でない所のクリックでは閉じない）。

| 読む口 | 中身 |
|---|---|
| `state` の `menu`・`wpMenu` | 開いているメニュー。無ければ閉じている。`menu` は `stop`、`wpMenu` は `group`・`wp`・`line`・`visit`・`q` と、下の値 |
| その `items` | 上から順に、項目ごとの `key`・`text`（画面の文）・`icon`（絵のパス。無ければ文だけ）・`group` と `rgb`（色の四角が付く項目のグループと、その色）・`sep`（上に線がある）・`disabled`（灰色で押せない）・`tip`（ツールチップ。灰色なら理由） |
| その `head` | 頭: `name`（切ったあとの名前）・`tip`（切ったときの全文）・`groups`（路線タブだけ。出ている 2 つまでの `id`・`name`・`rgb`）・`more`（3 つ以上のときの `+n`）・`groupsTip`（切った・省いたときの全部のグループ名）・`none`（どのグループにも入っていないときの文。どれかのグループの路線が始まる停留所では無い）。路線タブのハブは `name`・`tip` だけ |
| その `drawn`・`map`・`inside` | メニューと地図の四角（`x`・`y`・`w`・`h`、画面の割合）と、メニューの全体が地図の中にあるか。描いたあとの step で入る。読めないときは `drawnWhy`（下の `vehMenu.menu` と同じ値） |

路線タブの項目: 選択中のグループに入っていない停留所は `join`・`share`・`newgroup`・`hub`（どのグループにも入っていなければ `share` は無い）。選択中と別のグループの両方にあれば `join`（「〜だけにする」）・`leave`・`newgroup`・`hub`。選択中のグループだけなら `leave`・`newgroup`・`hub`。トラム専用の停留所を選択中のバスのグループに `share` すると、`join` と同じダイアログ（`trace` の `kind: "plan.share"`、`refused`）。ハブ（予定の停留所・除外されたターミナルでも）は、選択中のグループが停車するなら `hubskip`、しないなら `hubcall` の 1 つだけで、選択中のグループが無ければ開かない。ハブのメニューは、描いた H・HUB の札のそばに出る。

### 車両の行の右クリックのメニュー

車両の行の右ボタンの `Pressed` で、ゲームの PopoverWindow（停留所の行の「ターミナルを選択」と同じ窓。開くのはどちらか 1 つ）を、名前のボタンの左下に開く。項目は「売却する」「この車両を買い替え」「（選択中）グループ N に送る」「（新規作成）グループ N に送る」。送るの 2 つは、送り先が別のグループで路線があるときだけ出る（選択中と最後のグループが同じなら（選択中）だけ）。両回りループへは、押した時点で車両の少ない方の路線へ、同じ数なら右回りへ。項目を押すと、その時点で項目を作り直し、灰色になっていれば何も送らない。車両がもう元の路線にいなければ何も送らない。どれも Undo に入れず、グループを「変更あり」にしない。失敗だけを失敗のダイアログに出す。

| 読む口 | 中身 |
|---|---|
| `state` の `vehMenu.open` | メニューが開いているか |
| `state` の `vehMenu.menu` | 開いているメニュー: `vehicle`・`group`・`k`・`at`（`x`・`y`、画面の割合）・`drawn`（メニューの中身の四角 `x`・`y`・`w`・`h`、画面の割合。枠と padding の内側になる見込みで、ゲームではまだ照らしていない。描いたあとに入り、読めた最後の値が残る）・`drawnWhy`（最後の読みで `drawn` を読めなかった理由。読めたら無い: `noRef`（メニューの ref が取れない）・`expired`（ref が失効）・`noNode`（node が無い）・`getPosition: <ゲームのエラーの文>`・`noNumbers`（x・y が数でない））・`row`（開いたときの名前のボタンの四角、同じ形。`drawn.y` が `row.y + row.h` 以上なら行の下に開いている）・`protectedRead`（ミッションの守りを読めたか）・`items`（項目ごとに `key`・`shown`・`disabled`・`why`・`text`・`tip`・`dest`（送り先: `group`・`line`・`k`・`lane`（cw・ccw）・`n`・`counts`）） |
| `state` の `vehMenu.lastSent` | 最後に押した項目: `item`・`vehicle`・`group`・`k`・`line`・`sent`（コマンドを送った・ダイアログを開いた）・`ok`（ゲームの答え。来るまで `nil`）・`why`・`to`・`toGroup`・`toK`・`counts`・`reason`（送れなかったときのゲームの理由）・`dialog`・`seq`・`at` |
| `state` の `vehMenu.notOpened` | 最後に開かなかったときの `why`: `noVehicle`・`noGroup`・`gone`・`noPopover`・`noMenu`・`noWindow` |
| `state` の `vehMenu.closed` | 最後に閉じたときの `why`: `picked`・`onClose`（外のクリック・Esc）・`unmounted`（ゲームが窓を全部消した）・`planner`・`tab`・`listClosed`・`vehicleGone`・`groupGone`・`vehmenuclose`、ほかの行・停留所の行で開いたときはその理由 |
| `state` の `vehMenu.opens` | 開いた回数 |
| `trace` の `kind: "vehmenu"` | 開いた・開かなかった・押した・送った・ゲームの答え |

`map.liveSteps`・`liveCounts` は、最後に走った走行中の読みのもの。メニューの売却・送るの直後は、ゲームの答えのあとに時間を測らない読みが走るので、`map.liveMs`（時間を測った最後の読み）と別の読みの値になりうる。

灰色の `why`: `busy`（ほかの処理の途中）・`protected`（ミッションで守られた車両。ゲームの守りの一覧を読めたときだけ）・`protectedLine`（送り先の路線全体が守られている）・`mode`（バス・トラムを替えて、まだ路線を作っていない）・`kind`（グループと車両の種類が違う）・`onlyBus`・`onlyTram`・`nowire`（買い替えで架線を張る道があり、路線を作るのを待つ）・`destNowire`（送り先の路線に、このトラムが走れない架線の無い道がある。路線の行と同じ読み方: 手を入れていないグループは、ゲームの路線の道。変えたグループは、描いている道）・`empty`（買う編成が無い）。

`vehmenu` の答え: `opened`・`why`・`picked`（`ran`・`why`）・`dialog`（買い替えのダイアログの中身）・`confirmed`・`vehMenu`。売却と送るは、ゲームが答えたあとに返す。

右クリックのあとプランナーが閉じていると `state` は町の一覧だけを返すので、閉じたかどうかは `state` の `windowOpen` と、`mousetrace`（プランナーを開き直しても残る。町ウィンドウが開いていれば、プランナーが閉じていても読める）で読む。

### 路線の変更の読み直し

プランナーは、2 秒ごとの読みで、ゲームの路線（停留所の並びと、走っている車両の種類・車両の有無）を、いまのグループの元になった路線と比べる。同じ変化が 2 回続けて読めたら、作成前の変更が無いときは町を読み直し、あるときは路線タブの先頭に「路線が変更されています」と「読み直す」を出す。乗り場・通過点・名前・色・台数だけの違いと、貨物だけの路線、ほかの町だけの路線は変化に数えない。

`state` の `lineWatch`（読むだけ）:

| 欄 | 中身 |
|---|---|
| `changed` | 最後の読みで変わっていた路線の id（空なら変化なし） |
| `pending` | 作成前の変更があるか。`pendingWhy` はその種類（`changed` 作成済みのグループの変更、`new` 手で作ったグループ、ほかは最初のグループの `kind`・`mode`・`route`・`name`・`color`・`veh`・`noHub`・`start`・`stops`・`order`） |
| `waiting` | 読み直しを待っている理由。`busy`・`wayCheck`・`mapDrag`・`rowDrag`・`hold`（停留所をつかんでいる）・`name`（名前の入力中）・`menu`（地図のメニュー）・`terminal`（乗り場の選択）・`dialog`（入れ替え）・`farDepot`（遠い車庫の確認と、その前の失敗のダイアログ）・`switch`（バスとトラムの切り替えの確認）など。無ければ待っていない |
| `rereads` | このウィンドウで読み直した回数 |
| `lastMs`・`last` | 最後の読み直しの ms と、きっかけ（`auto`・`button`） |
| `shown` | 路線タブに「路線が変更されています」が出ているか |
| `reads`・`unread` | 比べた回数と、路線の一覧が読めなかった回数（読み直すと 0 から） |

読み直しは、`trace` の `lines.reread`（`by`・`lines` 変わった路線・`ms`・`before` と `groups` 前後のグループの数・`steps` モデルの段ごとの ms）に残る。失敗したときはログに warn が 1 行出て、画面は今のまま。読み直しはゲームの路線に何も書かない。ハブに停まるのに先頭がハブでないループは、次にプランナーを開いたときに回す（それまで `groups[].rotated` は `state` が `skipped`、`why` が `reread`）。比べる時間は `map.liveMs` に入る。

### 撤去された停留所

プランナーは、2 秒ごとの読みで、計画の停留所のうちゲームにあるはずのもの（移動の印の付いたものは元の停留所）、ハブのターミナル、グループの始まりの停留所が、ゲームにあるかを見る。駅グループの部品が無いか、駅が 0 なら「無い」（撤去のあともしばらく、駅が 0 の駅グループが残る）。駅の一覧が読めなかったときは「ある」とし、ログに warn が 1 行出る。2 回続けて「無い」と読めたら計画から外し、それがハブなら選び直す（`hubPick.from` が `gone`）。ほかの停留所と、作成前の変更は残る。「元に戻す」の履歴は空になる。外したあとの後始末（道の読み直し、ハブの選び直し、セーブなど）のうち、送る路線の中身を決める段が失敗したら、次の読みでその段から続ける（同じ失敗の warn は 1 行だけ）。ほかの段は、失敗しても warn を残して次へ進む。`dropped` は後始末が終わったときに増える。

「路線を作る」と「停留所を設置」は、送る前に、残っている後始末を済ませ、1 回読み、無いものを先に外す。後始末が残った回は何も送らず、失敗のダイアログ（`dialog`）を出す。ハブが替わったときと、外したら押せない状態になったときは、何も送らない（替わったハブでよければ、もう一度押す）。

`state` の `goneWatch`（読むだけ）:

| 欄 | 中身 |
|---|---|
| `seen` | 「無い」と読めて、まだ外していない駅グループの番号 |
| `waiting` | 外すのを待っている理由。`lineWatch` の `waiting` と同じ。無ければ待っていない |
| `dropped` | このウィンドウで外した駅グループの数 |
| `rest` | 残っている後始末の段の名前を順に。先頭が失敗した段: `hubs`（ハブの一覧から外す）・`streets`（道の読み直し）・`hub`（ハブの選び直し）・`settle`（案の当て直し）・`order`（順の整え）・`marks`（印と履歴）・`stopLines`（停留所の路線）・`options`（案の数字）・`save`。`settle`・`stopLines`・`options`・`save` は、失敗しても止まらず次へ進む。残っていなければ欄が無い |
| `last` | 最後に外したもの: `ids`（駅グループの番号）・`stops`（計画の停留所の id）・`hub`（ハブだったか）・`by`（`live` 2 秒ごとの読み、`build` 「路線を作る」、`place` 「停留所を設置」） |

外したことは、`trace` の `stops.gone`（`ids`・`stops`・`groups` 停まっていたグループ・`hub`・`by`、ハブだったら `newHub` と `rule`）に残る。画面に知らせる文は出ない。

### 遠い車庫の確認

「1 編成増やす」と「路線を作る」は、買う直前にゲームが選んだ車庫が、路線のいちばん近い停留所から直線で「プランナーの設定」の距離（`state.settings.values.fardepot`、初期設定は 2 km。`none` なら聞かない）以上なら、買わずに確認のダイアログを出す。トラムは線路と架線を敷いたあとに測る。「路線を作る」は、遠い路線の車両だけを残し、作り終わって失敗のダイアログが閉じたあとに 1 回だけ聞く。「この車庫で購入」を選んだ路線と車庫の組は、プランナーを閉じるまで聞かない。「入れ替え」と「この車両を買い替え」は聞かない。

ダイアログには、路線ごと（5 本まで）に車庫の名前と「車庫を見る」の行が出る。車庫は、プランナーが画面の真ん中を覆っていなければ画面の真ん中に、覆っていればプランナーの左右の広いほうの、端から 160 UI px 外に来る。この確認は外側のクリックでは閉じない。確認の間は、計画を変える操作・停留所の設置・「入れ替え」・元に戻す・やり直す・買う編成の選択を、作成中と同じく受けない（`mode` などの命令は `disabled`。`addconsist` と `replace` は `why` も付く）。タブ・地図・マウスを乗せるのは受ける。確認のウィンドウだけが外から外されたときは「やめる」になる。

`state` の `farDepot`（読むだけ。答えるまでの間だけある）:

| 欄 | 中身 |
|---|---|
| `from` | `add`（1 編成増やす）・`build`（路線を作る） |
| `shown` | ダイアログが出ているか。`false` は、失敗のダイアログなどが閉じるのを待っている |
| `text` | ダイアログの行と本文をつないだ全部の文（出ているとき） |
| `shownDepot` | 最後の「車庫を見る」。押していなければ無い。`depot`・`at`（車庫の位置）・`camera`（送った値と読み返した値、失敗なら `error`）・`shifted`（ずらしたとき `side`・`px`・`py` 狙った画面の点・`dx`・`dy` 地面での差 m、ずらさなければ `false`）・`why`（ずらさなかった理由: `clear` 覆っていない・`narrow` 空きが 100 UI px 未満・`scale` 倍率がまだ分からない・`toofar` 差がカメラの距離の 2 倍を超える・`nohit` 地面に当たらない・`unread` 読めない = ログに warn） |
| `items[]` | 残している路線ごとに `line`・`depot`（車庫の entity）・`name`（ダイアログに出る車庫の名前。読めなければ無い）・`m`（直線の距離）・`group`・`n`（買う数） |

`state` の `lastBuy`:

| 欄 | 中身 |
|---|---|
| `items[].depot`・`depotM`・`far` | 買った（買おうとした）車庫、路線からの直線の距離（m。位置が読めなければ無い）、遠いか |
| `items[].why` | 「1 編成増やす」で買わずに聞いたとき `asked`、答えのあとは `no`（やめる）・`nodialog`（ダイアログを出せなかった）・`busy`（ほかの作成や購入の途中だった）。「この車庫で購入」なら購入の結果に替わる |
| `held[]`・`heldAnswer` | 「路線を作る」が残した路線（`line`・`depot`・`depotM`・`group`・`k`・`n`）と、その答え（`yes`・`no`・`nodialog`・`busy`）。買った分は `items` の後ろに足される |

`trace` の `buy.farDepot` に、聞くことになったとき（`answer` が `asked`）と答えたとき（`yes`・`no`・`closed` プランナーが閉じた・`nodialog`・`busy`）の `from`・`lines`・`depots`・`m` が残る。残した分を買い終わると `buy.held` に台数と理由が残る。「車庫を見る」は `buy.farDepotShow` に `depot`・`line`・`shifted`・`why`・`error` が残る。距離が読めないときと、ダイアログを出せないときは、ログに warn が 1 行出る（前は今までどおり買い、後は買わない）。

### バスとトラムの切り替え

車両が走っているグループの種類を替えて「路線を作る」を押すと、何も変える前に確認のダイアログが出る。「切り替える」のあと、路線ごとに「1 編成買い、路線に入ったら前の種類を 1 台売る」をくり返す。バス → トラムは路線を先に、トラム → バスは最後に書き直す。町（円の外 300 m まで）に出入口のあるトラム車庫が無いときは、確認の本文の上に黄色の警告が出る（「切り替える」は押せる）。車庫は確認を出すときに読み直す。読めなければ警告は出ず、ログに warn が 1 行出る。途中で止まったグループは `status` が `changed` のまま残り、もう一度 `build` すると残りだけを続ける。確認のウィンドウだけが外から外されたときは「やめる」になる。

`state` の `switch`（読むだけ）:

| 欄 | 中身 |
|---|---|
| `groups[]` | `group`・`to`（bus・tram）・`targets`（路線の目標の台数。1 本目、2 本目。始めたときの台数に、あとから加わったか売れるようになって確認に出た前の種類の車両の数を足したもの。売れる前の種類の車両がいて新しい種類がいない路線は 1 以上で、足りないもう 1 本から移すか、1 台多く買う）。確認が出ている間は聞いているグループ、そのあとは途中で止まっているグループ |
| `lines[]` | 路線ごとに `group`・`line`・`from`・`to`・`sell`（売る車両の entity。確認が出ている間だけ）・`bought`・`sold`・`left`（残り）・`why`（止まった理由）。確認が終わったあとは、最後の `build` の結果 |
| `dialog` | 確認を待っている間だけ。`shown`（出ているか。`false` はほかのダイアログが閉じるのを待っている）・`text`（本文）・`warn`（本文の上の黄色の警告。町にトラム車庫が無いままトラムを買う切り替えのときだけ。無ければ欄が無い） |

`why`: `nodepot`（車庫がつながっていない）・`sell`（売却を断られた）・`setline`（買った車両が路線に付かない）・`move`（消える 2 本目からの移動を断られた）・`nowire`・`notrack`・`noway`（架線・線路・経路が無い）・`nopath`（路線に問題がある）・`hub`（ハブがトラムを受けない）・`far`（遠い車庫で「やめる」）・`changed`（待つ間に計画が変わった）・`unsold`（売却できない車両だけが残った）・`late`（確認で了承されていない前の種類の車両がある: あとから加わったか、途中で売れるようになった。今回は売らず、次の `build` の確認に出て、同じ数だけ新しい種類を買ってから売る）・`last`（新しい種類の車両が路線に 1 台も無いので、前の種類の最後の 1 台を売らなかった）・`unasked`（確認を通っていないグループ。何もしない）・`unread`、そのほか購入の失敗の理由。

`trace` には、確認の `build.switchAsk`（`answer` は `asked`・`refused`・`yes`・`no`・`changed`・`closed`・`nodialog`・`busy`。`noTownDepot` は、町にトラム車庫が無いと警告したか。車庫が読めなかったときと `refused` には無い）と、終わったあとに路線ごとの `build.switch`（`line`・`from`・`to`・`sold`・`bought`・`left`・`why`・`unsold`）が残る。

### トラムの編成のウィンドウ

路線タブの下のトラムのボタンで開く。保存した編成と走行中の編成から選ぶ画面（`pick`）と、販売中の車両で編成を組む画面（`edit`）がある。何も買わないので、車庫もお金も要らない。保存した編成はセーブのキー `hummer_tram_consists` に残る。

`consistedit` の `what`:

| `what` | ほかの引数 | 内容 |
|---|---|---|
| `show` | `key` | 選ぶ画面の行を押して、右側に出す |
| `sort` | `col`（capacity・topSpeed・length・price） | 見出しを押して並べ替える。同じ列をもう一度で逆順 |
| `new`・`edit`・`copy` | なし | 「新しい編成」・「編集」・「複製して編集」。組む画面に移る |
| `delete`・`answer` | `answer` は `yes` | 「削除」は確認を出すだけ。`answer` で「削除」（on）・「キャンセル」（off）を押す |
| `add` | `key`（組む画面の `lists[].rows[].key`。車両のファイル名） | 車両を編成の終わりに追加する |
| `more`・`less`・`flip` | `i` | 編成の `i` 行目を 1 両（1 組）増やす・減らす・反転する |
| `move` | `i`・`to`・`place` | `i` 行目を `to` 行目の前（`before`。何も付けなければこちら）か後ろ（`after`）へ移す。ドラッグで落としたときと同じ処理 |
| `name` | `text` | 名前を入れる |
| `save`・`back` | なし | 「保存」（選ぶ画面に戻り、その編成が右側に出る）・「一覧に戻る」 |
| `use` | なし | 「この編成を選択」。選ぶとウィンドウが閉じる |

`why`: `closed`（開いていない）・`screen`（その画面に無い）・`key`・`row`・`column`（無い行や列）・`same`・`saved`（保存した編成ではない）・`missing`（車両が見つからない）・`ended`（販売終了で増やせない）・`motor`・`seats`・`name`（動力車・旅客の乗れる車両・名前が無い）・`busy`・`refused`（選べない。理由は `can.use`）・`unread`・`version`・`write`（保存した編成を読めない・新しい形式・書けない）・`dialog`（確認を出せない）。

`state` の `consistWin`（読むだけ）:

| 欄 | 中身 |
|---|---|
| `open` | 開いているか。閉じていれば、ほかの欄は無い |
| `screen` | `pick` か `edit` |
| `sel`・`chosen`・`once` | 右側に出している編成・いま買う編成のキー・保存せずに選んだ編成があるか |
| `saved`・`savedRead` | 保存した編成の数・読めたか |
| `lists[]` | 一覧。`kind` は `saved`・`running`（走行中の編成）・`onsale`（1 編成も走っていないときの「販売中の車両」）・`motors`・`trailers`、`note` は空のときの文、`rows[]` は `key`・`name`・`under`（下の行）・`note`（「販売終了」など）・`cells`（定員・最高速度・長さ・価格）・`cut`（名前が切れているか） |
| `onSale`・`left[]`・`saleErr` | 組む画面だけ。販売中の数、出していない車両と `why`（`year`・`road`・`tags`・`freight`・`unread`）、読めなかった理由 |
| `edit` | 組む画面だけ。`id`（編集中の保存した編成）・`name`・`print`（中身。`:50;:51r` は 50 のあとに反転した 51）・`rows[]`（`name`・`n`・`models`・`reversed`・`mu`・`more`）・`warn`（黄色の文。選べない理由） |
| `can` | ボタンごとに `yes` か、押せない理由の文（理由を出さないときは `no`）。`use`・`edit`・`copy`・`delete`・`save` |
| `sums` | 右側の合計 |
| `sort`・`asc`・`msg`・`ask` | 並べ替えの列・昇順か・失敗の文・削除の確認が出ているか |

本物のマウスでのドラッグは e2e から送れない。`move` で並べ替えの処理だけを見る。

### 編成の追加

バスの編成の一覧の横の「＋」は、ハブにいちばん近い自分の車庫（その種類の車両を出せて、出入り口があるもの）で、ゲームの車両の購入ウィンドウを開く。買われた車両の編成を一覧に追加して選び、車両はすぐ売る。追加した編成はセーブに 1 つの一覧で残り（モデルはファイル名で持つ）、どの町のプランナーでも出る。

`state` の `consistAdd`（読むだけ）:

| 欄 | 中身 |
|---|---|
| `open` | 自分が開いた購入ウィンドウが開いているか |
| `phase` | `waiting`（開くのを数フレーム待っている）・`open`・`closed`・`dropped`（待つ間にやめた）・`failed`。まだ押していなければ無い |
| `why` | 閉じた・やめた理由: `onClose`（ウィンドウの ×）・`bought`（受け取った）・`planner`（プランナーを閉じた・開き直した）・`nodepot`（待つ間に車庫が無くなった）・`replaced`（ゲームの「車両の置き換え」のウィンドウに取って代わられた）・`replaceVehicles`・`modifyVehicles`・`buyVehicles`（待つ間に、ゲームのそのイベントで別の購入ウィンドウが開かれた） |
| `replay` | 「＋」のウィンドウの上に開かれた「車両の置き換え」を、中身が混ざらないように外して、数フレームあとに開き直す記録。まだ起きていなければ無い。`phase` は `waiting`・`sent`（開き直した）・`dropped`（やめた）・`failed`、`why` はやめた理由（`replaceVehicles` = 別の置き換えに差し替え・`modifyVehicles`・`buyVehicles`・`plus` = 「＋」を押した・`planner`・`error`）、`sent` は開き直した回数の合計 |
| `kind`・`depot` | 開いた種類と車庫 |
| `depots` | 見つかっている車庫（`bus`・`tram`）。バスの車庫が無ければ「＋」が灰色。10 秒ごとと、「＋」を押したときに読む |
| `got[]` | 一覧に追加した車両（バスだけ。トラムを渡すと売るだけで、一覧には追加しない。新しい順は後ろ。最後の 20 件） |
| `sold[]` | 売った車両。`value` は売った額 |
| `kept[]` | 売らずに車庫に残した車両と `why`: `unread`（編成を読めない）・`owner`（自分の車両でない）・`line`（路線に入っている）・`notindepot`（車庫にいない）・`notime`（買った時刻を読めない）・`old`（買ってから 1 日より経っている）・売却の失敗の理由 |

受け取るたびに、`trace` の `consist.add` に 1 件（`by` は `store` か `consistgot`、`vehicle`・`kind`・`models`・`listed`・`sold`・`value`・`why`）、購入ウィンドウの開閉は `consist.store` に残る（置き換えのウィンドウの開き直しは、`phase` の代わりに `replay` と `why`）。e2e では購入ウィンドウの中のボタンを押せないので、`consistadd` でウィンドウの開閉を見て、受け取りは車庫で買った車両を `consistgot` に渡して見る。作成・購入の途中や遠い車庫の確認の間に届いた編成は、一覧に追加して売るが、選んでいるものは変えない。

### 重さの記録

開くとき・開いている間の時間は、ゲームを変えずに読める（ms。時計が無いときは `nil`・`false`）。

| 読む口 | 中身 |
|---|---|
| `state` の `map.openTimes` | 開いたときの `snapMs`（町の読み）・`openMs`（読みを含めたモデル全体）・`rotateMs`（ハブを通るループの向き）・`liveMs`（開くときの走行中の読み）・`totalMs`（後ろ 3 つの和）。`steps`: モデルの段ごとの ms（`snapshot` 町の読み・`town` 路線と建物の整理・`residents` 住民の読み・`candidates` 停留所の候補・`options` 配置案（計画がまだ無いときだけ。保存した計画は `optionsAgain` の 1 回だけで、`options` はほぼ 0）・`roads` 地図の道・`router` 道の図・`pathProbe`・`reads` 年や字の大きさなどの読み・`plan` 保存した計画の読み込み・`stores` 経路と並びの保存の読み・`groups` グループの読み込み・`consists` 編成・`optionsAgain` 配置案（計画を読んだあと）・`reapply` 配置案の当て直し・`lanes` レーンの読み・`ways` 経路の用意・`view` 地図の範囲・`save` 保存）。`stepsMs`（`steps` の和）・`restMs`（`openMs` − `stepsMs`。どの段にも入らない時間）。`ways`: 開くときの経路の用意の段ごとの ms（`lineTerms` 作った路線の乗り場の読み・`lanes`・`insert`・`bhp` カスタムのグループ・`standard` 標準のグループ・`records` 記録・`waypoints` 通過点・`others` ほかの路線）。`live`・`liveGroups`・`liveCounts`: 開くときの走行中の読みが `LIVE_SLOW_MS` 以上のときだけ、その段ごとの ms と、遅いグループと、回数（下の `liveSteps`・`liveGroups`・`liveCounts`） |
| `state` の `map.firstDraw` | 最初の描画: `ms`（プランナーの本体の頭から終わり）・`plannerMs`（本体のうち地図を除く）・`mapMs`（地図の最初の描画） |
| `state` の `map.liveMs` | 2 秒ごとの走行中の読みの、最後の 1 回 |
| `state` の `map.liveSteps` | 最後の走行中の読みの段ごとの ms。グループごとの読みは、読む口ごとに全グループの和（`vehicles`・`waiting`・`problems`・`relayFix`・`lineStops`・`platforms`・`wpStreets`・`names`・`freqs`）。作った路線がトラム車庫につながるかは、走行中の読みでは聞かない（車両を買うときだけ）ので `depot` の段は無い（線路を敷く道のための問い合わせは `ways` に入り、道を読み直したか路線の道が変わったときだけ）。ほかに `consists`（年・字の大きさを含む）・`ways`・`depots`・`replan`・`lifespan`（耐用年数と色の読み）・`lifeFailures`・`cut`・`wpKey`・`terminals`・`record`（乗車率の記録）・`warnings` |
| `state` の `map.liveGroups` | 最後の走行中の読みで時間のかかったグループ 5 つまで: `"<グループ id>:<ms>,…"`（遅い順）。時計が読めないときは無い |
| `state` の `map.liveCounts` | 最後の走行中の読みの回数: `depotSearches`（ゲームに車庫を探させた回数。走行中の読みは探さないので、いつも 0）・`routesBuilt`（`warnings` の中で地図の経路を作り直したグループの数）・`trackBuilt`（`warnings` の中で線路の計算をし直したか） |
| `state` の `otherWays` | ほかの路線の経路の探索: `candidates`（この町のグループでないバス・トラムの路線）・`outside`（そのうち、停留所も停留所の間の直線も道を読んだ円から `OTHER_REACH`（500 m）と区間の直線の長さ × `OTHER_REACH_SHARE`（0.25）の和より遠く、探さなかった路線）・`lines`・`legs`・`found`・`none`・`ms`・`asked` |
| `state` の `map.openTimes.links` | 旅客の鉄道駅・港・空港が道路につながっているかの読み（`snapMs` に含まれる）。`ms`・`stations`（調べた駅の数）・`links`（見つけた接続の本数の合計。接続は建物ごとに数え、同じ建物の旅客の駅なら別の駅グループの分も入る）・`edges`（地図全体で接続のある edge の数）・`apart`（つながっていない駅の数）・`unread`（分からなかった駅の数。つながっているものとして扱い、`trace` の `log` に `streetlinks` の 1 行が残る）。調べる駅が無い町では無い |
| `trace` の `window.open` | 上の `openTimes` の欄（`steps`・`restMs`・`ways`・`live`・`links` も） |
| `trace` の `window.draw` | 上の `firstDraw` の欄（開いてから最初の走行中の読みのときに 1 回） |
| `trace` の `streets.reload` | 道の読み直し 1 回ごと: `why`（だれが: `track`・`placed`・`depots`・`hubtrack`・`waypoints`・`cut`・`e2e`）・`ms`・`streets`（道の数）・`same`（今の道と同じで、何も捨てなかった）・`ifChanged`（同じなら捨てない読み方か） |
| `trace` の `otherways` | ほかの路線の経路を探したとき 1 回（`otherWays` と同じ欄） |
| `trace` の `ways.reuse` | カスタムのグループの経路を、前に開いたときの答えから使ったか、探して残したとき、経路の用意 1 回につき 1 件: `town`・`groups`・`lines`・`legs`（前の答えを使ったグループ・路線・区間の数）・`searchedGroups`・`searchedLines`（探したグループ・路線の数）・`kept`（探して残した路線の数）・`why`（前の答えと何が違ったか: `none` 残したものが無い・`streets` 道・`lanes` レーンの読み。同じなら無し。`noLanes` レーンの読みが無く残さない）・`homes`（住民の数が違い、住民を重み付けするグループの答えを捨てた: `homes`）・`checkMs`（前の答えと同じかを比べた ms） |
| `trace` の `ways.platforms` | 標準のバスのグループの経路を探したとき、グループ 1 つにつき 1 件: `group`・`platforms`（`mode`・`lines`・`ms`・`searches`（一周で乗り場を選ぶのに掛かった ms と探索の数）・`round`・`greedy`（選んだ 1 周と、前から順に選んだ 1 周）・`changed`・`capped`・`why` ほか。どれも描く線の分）。片回りの向きを比べるために探し、描かなかった向きの分は `otherMs`・`otherSearches` に分けて出す。遅いときの 1 行 `routesearchslow` の ms には両方を足す |

`trace` の `log` に、開くのが `OPEN_SLOW_MS`（500 ms）以上のとき `openslow`、走行中の読みが `LIVE_SLOW_MS`（200 ms）以上のとき `liveslow` が 1 行（`liveslow` は、同じ行が直前の記録 20 件の中にあるときだけ、その行に数えて足す）。どちらも info で、MOD の設定「操作と作成の記録をログに出力」がオンのときだけ stdout.txt に出る。`openslow` の行と欄には、モデルの遅い段（`steps`・`restMs`）・経路の用意の段（`ways`）・開くときの走行中の読みの段（`live`。遅いときだけ）、`liveslow` の行と欄には、段（`steps`）と遅いグループ（`slowest`）も入る。

カスタムのグループの経路は、プランナーを閉じて開き直したとき、道（読んだ道の全部の欄と、読んだ円）・レーンの読み・グループの停留所の並び・停留所の乗り場（車両のノードと、種類ごとの乗り場）・ハブ・重み付け・車両の種類と最高速度・乗り場の選び方・作った路線の乗り場と通過点・（住民を重み付けするグループは）道ごとの住民の数が前と全部同じなら、前に探した答えを使う（探し直したときと同じ答え。カスタムのグループの自動の並びを決める探索も同じ）。前の答えは町ごとに 4 町まで、ゲームを読み込み直すまで持つ（セーブには書かない）。区間がゲームの探索に回ったもの（BHP の探索で届かなかった区間がある路線）は残さない。前の答えを使ったときも `trace` の `ways.search` は出る（区間の `ms` は前に探したときの値）ので、探したかどうかは `ways.reuse` で読む。全部を前の答えから使ったグループには `route.search` が出ない。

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

### 耐用期限

Age of Mobility（`hummer_age_of_mobility`）の経年劣化（設定 `vehicle_aging`）がオンのゲームだけ、耐用期限に達した車両の年数を赤にし、その路線の行にアイコンを出す（仕様 11.67）。

| 欄 | 中身 |
|---|---|
| `aom.state` | `on`（見せる）・`off`（Age of Mobility はあるが経年劣化がオフ）・`none`（Age of Mobility なし）。無い = まだ分からない（見せない） |
| `aom.source` | どこで読めたか: `params`（ウィンドウの側の `getModParams`）・`save`（GUI スクリプトがセーブデータ `hummer_bus_hub_planner.aom` に残した値） |
| `aom.raw` | 読んだ `vehicle_aging` の値（`1` オフ・`2` オン。鍵が無いときは無い = 初期設定のオン。1・2 以外の値はオンとして扱う）。`getModParams` の Age of Mobility の項目が空の表（鍵が 1 つも無い）なら、読めなかったものとしてセーブデータの値を使う |
| `aom.present`・`aom.aging` | Age of Mobility があるか、経年劣化がオンか |
| `aom.why` | `params` で読めなかった理由（例 `params: empty`） |
| `groups[].lineRows[].lifespanSlot` | 路線の行にアイコンの場所（18＋隙間 4）を取っているか。`aom.state` が `on` の間、全部の行で `true` |
| `groups[].lineRows[].lifespanReached` | その路線の、耐用期限に達した車両の台数（`on` の間だけ） |
| `groups[].lineRows[].lifespanIcon`・`lifespanTip` | アイコンを出しているか（台数が 1 以上）と、そのツールチップ |
| `groups[].lineRows[].lifespanVehicles` | 耐用期限に達した車両の entity の一覧（`on` で 1 台以上のときだけ） |
| `vehicleRows[...].rows[].reached` | その車両が耐用期限に達しているか（`on` の間だけ `true` になる） |
| `vehicleRows[...].rows[].ageClass` | 年数の字の class（達していれば `negative` を含む） |
| `vehicleRows[...].rows[].ageTip` | 年数のツールチップ（`Lifetime Reached`・`{total} of Lifetime ({age} Remaining)` の訳、または `Age` の訳） |
| `vehicleRows[...].rows[].purchase`・`lifespan` | 判定のもとにした購入の時刻と耐用年数（ゲームの ms。読めた車両だけ） |

例（`on`、右回りの路線に達した車両が 1 台）:

```
"aom": {"state": "on", "source": "save", "raw": 2, "present": true, "aging": true, "why": "params: ..."}
"lineRows": [{"k": 1, "lifespanSlot": true, "lifespanReached": 1, "lifespanIcon": true, "lifespanTip": "耐用期限に達した車両：1", "lifespanVehicles": [26591], ...},
             {"k": 2, "lifespanSlot": true, "lifespanReached": 0, "lifespanIcon": false, ...}]
"vehicleRows": {"3:1": {"rows": [{"age": "21 年", "reached": true, "ageClass": "bhp-text, negative, ...", "ageTip": "耐用期限に到達"}]}}
```

**入れ替え**: `on` の間は、選んである編成と同じ形式の車両でも、耐用期限に達したものは「入れ替え」の対象になる（達していない同じ形式の車両はそのまま。形式が違う車両は今までどおり全部）。`off`・`none`・まだ分からない間は今までどおり、形式が違う車両だけ。行の `replace.n`・`replace.cost` と、ダイアログの数・費用・送る車両は、同じ選び方から出る。同じ形式で達した車両が 1 台も無く、形式が違う車両も無ければ、`replace.why` は `same`。

| 欄 | 中身 |
|---|---|
| `groups[].lineRows[].replace.other`・`replace.aged` | 行の `replace.n` のうち、形式が違う車両の数と、同じ形式で耐用期限に達した車両の数（押す前の値）。`other` が 0 で `aged` が 1 以上のとき、ボタンのツールチップは耐用期限に達した車両の数を言う文になる |
| `lastBuy.targets.other`・`lastBuy.targets.aged` | 最後の「入れ替える」で入れ替えに回した車両のうち、形式が違うものの数と、同じ形式で耐用期限に達していたものの数（`lastBuy.action` が `replace` のとき） |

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
| `lm` | 路線マネージャーのボタン（下の「路線マネージャーのボタン」）: `installed`・`why`・`nameWatched`・`nameWhy`・`rows`・`named`・`forgot`・`failed`・`selected`・`drawn`・`last` |
| `bar` | 下のボタンの帯: `installed`（包みが入ったか）、`why`（入らなかった理由）、`calls`（帯の呼び出しを受けた回数）、`draws`（包みの描画の回数）、`missing`（路線・車両・駅の帯なのに、そのウィンドウのプラグインの知らせが無かった回数。産業ウィンドウの「設定」の帯は駅の帯と同じ tag なので、ここに数える）、`stepAside`（ほかの MOD が帯を置き換えていたので足さなかった回数）、`failed`（包みの中の失敗の回数）、`bars`（帯ごとの最後: `kind`・`entity`・`added`（足したか）・`where`（`primary`・`secondary`）・`why`（足さなかった理由）・`tags`（バニラのボタンの tag の一覧）・`recipe`（帯を呼んだウィンドウのレシピの名前。例 `LineWindowContent`・`VehicleWindow`・`StationGroupWindowContent`）・`calls`・`shown`（帯のボタンの最後の答え。まだ読んでいなければ欄が無い）。新しい 20 個、新しい順） |

押下（`jump` の答えの `jump`、`state.jump`、`trace` の `jump.press`）:

| 欄 | 中身 |
|---|---|
| `kind`・`entity`・`line` | 押したウィンドウの種類と entity、車両のときはその路線 |
| `via` | 押したボタン: `bar`（下の帯）・`title`（通知の下）・`linemanager`（路線マネージャーの操作の行。`lmjump` の命令も）。`jump` の命令では欄が無い |
| `town`・`from` | 開いた町、前にプランナーが開いていた町 |
| `action` | `open`（閉じていた）・`switch`（別の町で開いていた）・`refocus`（同じ町で開いていた。読み直さない）・`reload`（同じ町で開いていたが、プランナーが知らない路線・停留所だった。または路線の作成の途中 = `busy: true`）・`none`（いまボタンを出さないもの。`why`）・`failed` |
| `group`・`list`・`k` | 選んだグループ、開いた一覧（`vehicles`・`stops`。無ければ一覧は開かない）、路線の番号（両回りの 2 本目は 2） |
| `why` | 路線タブを開くだけにした理由（`the hub`・`in no group`・`not a stop of the plan`・`no group`・`no group: outside` など） |
| `missing` | 読み直しても見つからなかった。同じものをもう一度押しても読み直さない |
| `mark` | この押下で付けた行の印の番号（`state.mark.n`）。印を付けない押下（路線・ハブ・グループの無い停留所）では欄が無い |

例:

```
python3 tf3ctl.py mod hummer_bus_hub_planner jumpshow '{"kind": "line", "entity": 26101}' --read-only
→ {"now": {"kind": "line", "entity": 26101, "show": true, "town": 4512}, "drawn": [...]}   （押す前: last は無い）
python3 tf3ctl.py mod hummer_bus_hub_planner jump '{"kind": "vehicle", "entity": 26590}'
→ {"changed": true, "jump": {"action": "open", "town": 4512, "line": 26101, "group": 1, "list": "vehicles", "k": 2, ...}}
python3 tf3ctl.py mod hummer_bus_hub_planner jumpshow --read-only
→ {"bar": {"installed": true, "calls": 3, "missing": 0, "bars": [{"kind": "line", "entity": 26101, "added": true, "where": "primary", "tags": ["entityWindow.line.manageLine"], "shown": true}, ...]}, ...}
```

#### 路線マネージャーのボタン

路線マネージャーで、路線を 1 本だけ選んだときの操作の行（自動の名前 A+・色・購入の行）の、A+ の左に出るアイコンだけの「プランナーを開く」（仕様 11.74。ツールチップは `BHP_OPEN`、ボタンの id は `hummer_bus_hub_planner.lm_button`、tag は `hummer_bus_hub_planner.lineManager.open`）。出すかは、路線ウィンドウのボタンと同じ判定（`jumpshow` の `now` に `kind = line` で渡したときと同じ）を、出たときと、そのあと 1 秒ごとに読み直し、答えか選んだ路線が変わったときだけ描き直す。押すと、押した時点で選ばれている路線で、路線ウィンドウのボタンと同じ押下（`via = linemanager`）。プランナーはバニラの既定のウィンドウの入れ物に開く（画面の下のバーのボタンと同じ）。

- 行は差し替えず、`button_react_util.makeIconToggleButton` を包む。A+ の絵（`symbol_autorename.tga`）で `LinePanelActionButtons` から呼ばれたときだけ、いつも「横並び{ このボタン, A+ }」を返す（路線が BHP の扱えないもの・2 本以上を選んだときも同じ形で、ボタンの側が何も描かない）。ほかの呼び出しはバニラのまま。ほかの MOD の同じ包みと重なり、並びの左右は読み込みの順の成り行き。
- 選ばれている路線は、行の下の名前の行（1 本だけ選んだときだけある `LineOrDepotNameFilling`）が描く `line_react_util.LineCargoDisplay` を包んで読み、その名前の行が消えたら（2 本以上・車庫・閉じる）忘れる。この包みは、最初に A+ が描かれたときに入る。
- 車庫の行は A+ を描かないので、ボタンは出ない。

`jumpshow` の `lm`（路線マネージャーは命令に答えない。町ウィンドウかプランナーを開いてから読む。ふつうのプレイで開いている路線マネージャーに、命令を待つ読みを走らせないため）:

| 欄 | 中身 |
|---|---|
| `installed`・`why` | 包みが入ったか、入らなかった理由（欄が無い本体の版など。stdout に `[BHP] warn the line manager's planner button: ...` が 1 行） |
| `nameWatched`・`nameWhy` | 名前の行の包みを試したか、入らなかった理由（入らないと路線が読めず、ボタンは出ない） |
| `rows` | A+ の横にボタンを並べた回数 |
| `named`・`forgot` | 名前の行で路線を読んだ回数、名前の行が消えて忘れた回数 |
| `failed` | 包みの中の失敗の回数（バニラの A+ だけを返した） |
| `selected` | いま選ばれている路線（名前の行のもの）。無ければ欄が無い |
| `drawn` | ボタンの最後の描画: `line`・`show`・`town`（出したとき）・`why`（出さない理由。路線の判定の理由か `no line chosen`・`not read yet`） |
| `last` | このボタンの最後の押下（`jump.press` の答え。選ばれた路線が無いときは `action = none`・`why = no line chosen`） |

押す口: `lmjump`（引数なし）。ボタンの onValueChange と同じ関数で、いま選ばれている路線を押す。答えは `jump` と同じ形（`jump` の欄）。

```
python3 tf3ctl.py mod hummer_bus_hub_planner jumpshow --read-only
→ {"lm": {"installed": true, "rows": 4, "selected": 26101, "drawn": {"line": 26101, "show": true, "town": 4512}}, ...}
python3 tf3ctl.py mod hummer_bus_hub_planner lmjump
→ {"changed": true, "jump": {"action": "open", "via": "linemanager", "kind": "line", "entity": 26101, "town": 4512, "group": 1, ...}}
```

#### 押した行の印

停留所・車両のウィンドウから開くと、開いた一覧（停留所の一覧・車両の一覧）の中の、押した停留所（車両）の行に地の色（class `bhp-row-mark`、NeutralLight × 0.25）が付き、一覧がその行までスクロールする（押した 1 回だけ）。路線・ハブ・グループの無い停留所からは付けない。同じ停留所が一覧に 2 回あるときは最初の行だけ、ほかのグループの一覧には付けない。

消えるのは: 別のグループを選ぶ（見出しの押下、地図の停留所の印・路線の線の押下、どの道でも）、停留所・車両の一覧の開閉（どのグループでも）、ほかのグループの見出しの操作（＋／−、色、運行記録の開閉、「1 編成増やす」、入れ替え、路線マネージャー）、印の行でない行のボタン（停留所の行の「位置へ」・ターミナルの選択、車両の行の「追う」・車両ウィンドウ）、計画を変える操作（停留所の追加・移動・削除、Undo、やり直し、「路線を作る」、停留所を置く、地図で停留所を動かす。印のグループの見出しの ＋／−・種類・バス／トラム・HUB・おすすめの順・経路の設定も、計画を変える操作なので消える）、タブの切り替え、行に印を付けない押下（路線・ハブ・グループの無い停留所のウィンドウから開く。`jump` の命令も同じ）、プランナーを閉じる。消えないのは: 印の行そのもののボタン（同じ停留所でも、ほかのグループの一覧の行・同じ一覧の 2 つ目の行は、印の行でない）、印のグループの見出しの、計画を変えない操作（色・運行記録・路線マネージャー・入れ替え・1 編成増やす）、同じグループの選び直し、グループも行も持たない操作（下の欄の編成の選択、ズーム、地図を動かす、範囲の表示）、メニュー、マウスが乗るだけ、2 秒ごとの読み直し、描き直し、何も変わらなかった操作。行に印を付ける押下では、印は新しい行へ移る。

`state.mark`（`layoutrect` の `mark` も同じ欄に、位置を足したもの）:

| 欄 | 中身 |
|---|---|
| `kind`・`group`・`stop`・`vehicle`・`vehK` | 印の行: `stop`（計画の停留所の id）か `vehicle`（entity）、そのグループと車両の一覧の鍵。印が無いときは欄が無い |
| `n` | 印の番号（押すたびに増える。`jump` の答えの `mark`） |
| `drawn`・`via` | 最後の描きでその行を描いたか。`via` は行の ref の出どころ（`stoprow` = 停留所の行、`ref` = 車両の行とグループの最初の停留所の行） |
| `gone` | 最後に印を消したもの: `by`（操作の名前。`setCurrent`・`pickAt`・`clickStop`・`toggleStops`・`rowLocate`・`toggleRecord`・`openVehicleWindow`・`setTab`・`undo`・`plan changed`・`group changed`・`jump`・`close` など）、`draw` |
| `scroll` | 印と一緒に頼んだスクロール: `target`（`row` = 行へ、`section` = 行が描かれず、グループのセクションへ）、`rowWhy`（`section` にした理由: `the row was not drawn`・`no node ref on the row`・`the mark is gone`）、`tries`（ensureVisible を呼んだ回数）、`ok`、`reached`（一覧の中に入った）、`why`（届かなかった理由: `no ensureVisible on the ref`（この版の ref に無い）・呼んだときのエラーの文） |
| `rect`・`inScroll`・`topInScroll`・`tall`・`why` | `layoutrect` だけ: 行の四角（画面の px）、一覧の中に入っているか、読めなかった理由 |

一覧の行の記録（`groups[].rows[]`、`vehicleRows` の行）には、印の行に `mark: true` が付く。スクロールの呼び出しの細部は `layoutrect` の `card.tried`（`target` が `row` のとき、`calls[].card` は行の四角）。届かないとき（ensureVisible が無い・失敗・3 回で入らない）は地の色だけが残り、ログの行は出ない。

`trace` には、帯の包みを入れたとき `jump.barinstall`（`installed`・`why`）、帯ごとの記録が変わったとき `jump.bar`（`kind`・`entity`・`added`・`where`・`why`・`tags`）が 1 行ずつ（同じ帯を描き直しただけでは書かない）。

### series

`entries` に、描いた線と印を下から順に返す（`order`・`kind`・`color`・`width`・`xy` と、種類ごとの持ち主）。`kind` は次のどれか:

`building`・`road`・`otherLine`・`route`・`stopRect`・`track`・`range`・`endBar`・`hover`・`stopNumber`・`marker`・`oneway`・`onewayEdge`

`road`・`building` は数が多いので、`kind` で名指ししたときか `points: true` のときだけ `entries` に入る（ほかは `counts` の数だけ）。`limit` の初期設定は 300。

`stopRect` と `marker` の `colourFrom` は色の由来。停留所タブでは `neutral`（既存）・`loose`（路線なし）・`planned`（設置予定。橙）・`delete`（削除の印。赤）・`moveFrom`（移動の元の場所。掴んでいる間の、もとの場所も。白い枠だけで、`stopRect` に `outline: true` が付く）。`marker` に付くのは、乗り場を読めず丸い印で描いたときだけ。移動の元の場所の `marker` は `mark: stopFrom`（まだ動かしていない停留所を掴んでいる間は、その停留所の `marker` のまま）。凡例は `bars.legend` に `delete`（削除の印があるときだけ）と `moveFrom`（移動があるときだけ）。

駅の印の `marker` には `station`（`rail`・`harbour`・`airport`。飛行場とヘリポートも `airport`、船も飛行機も止まるものは `harbour`）が付く。道路につながっていないもの（黄色の印）には `apart: true` が付き、`tooltip` の 2 行目がその文になる。鉄道駅は `mark: candidate` と `candidate`（id）、港と空港は `mark: port` と `port`（id）。1 つの建物に駅グループが 2 つある空港でも、印は 1 つ（`port` は id の小さいほう）。

### paths

`groups[].lines[]` に、`stops`（並ぶ順）・`length`（1 周の m）・`legs`。`legs[]` は `from`・`to`・`road`（道でつながるか）・`length`・`edges`（通る道）・`xy`・`source`（`vanilla`・`bus` = ゲームの探索、`bhp` = カスタムの重みの探索、`line` = ゲームの路線の乗り場と通過点から（作成済みで変更の無いカスタムの全部の区間）、`lineBhp` = その区間がゲームで読めないとき、今の乗り場の間のカスタムの探索、`none`・`self` = 道が見つからない）。`platformChoice` は乗り場の選び方の記録で、`lenUnread`・`lenGuessed` は長さを読めなかった・見積もった区間の数。作成済みで変更の無いカスタムの区間には `calc`（いまの設定で計算した経路。`source`・`edges`・`cost`（秒）・`newTrack`・`missWhy`）も付く。`points: false` で点を省く。

`trace` の `route.update` は、計算した経路との比べの答え（`groups[].routeUpdate`・`routeSame`）が変わったときだけ 1 行。`build.legs` の `update: true` はそのための作り直しで、`skipped` があれば、押したときに違いが無くなっていた（その理由）。

### trace

プランナーの操作（`ui.*`）、経路の探索（`ways.*`・`route.*`）、「路線を作る」の各段（`build.*`）、ゲームへの命令と答え（`cmd`・`cmd.done`）、警告（`log`・`warn.change`）の記録。

```
python3 tf3ctl.py mod hummer_bus_hub_planner trace '{"kind": "build,cmd", "n": 500}' --read-only
```

MOD の設定「操作と作成の記録をログに出力」をオンにすると、同じ記録がゲームのログ（stdout.txt）にも `[BHP] info trace ...`・`[BHP] debug trace ...` の行で出る。`[BHP] error`・`[BHP] warn` の行は、設定によらず出る（同じものは 1 回）。

### layoutrect

`rects`（画面の px）と `ui`（UI の px）に部品ごとの四角、`gaps` に隙間。`gaps.sideBottom` は右の列の下の端 − 左の列の下の端で、0 なら高さがそろっている。グループが 3 つ以上あるときに読む。`gaps.scrollRoom` は一覧をスクロールできる量、`row1` はグループの 1 行目の部品の幅と見積もり（部品の並びは、色・名前・空き・HUB・バス／トラム・種類・停留所の数。固定の分は、字の大きさが小のとき 329 UI px。部品の間は、小 8・中 6・大 4）。`rename` は帯の鉛筆、`nameinput` は名前の入力欄で、描かれているほうだけが入る。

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
