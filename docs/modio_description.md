**You decide the lines. The planner draws them on the map and builds them for you.**

- Sort a town's stops into groups around a hub. The map shows each group's route right away.
- Set a group's Route to "Custom" to choose how strongly it avoids residential streets and corners.
- When you are happy with the plan, press "Build lines". The lines are built and their vehicles are bought.

**Deutsch:** Bus- und Tramlinien planst du hier selbst, statt sie automatisch erstellen zu lassen. Du teilst die Haltestellen einer Stadt auf der Karte in Gruppen ein und siehst sofort die Route jeder Gruppe. Mit der Einstellung "Angepasst" legst du fest, wie stark die Route Wohnstrassen und häufiges Abbiegen meidet.

Im Spiel ist die Mod auf Deutsch. Die ganze Beschreibung kannst du dir im Browser übersetzen lassen: Öffne mod.io/g/transportfever3/m/bus-tram-hub-planner und nutze die Übersetzungsfunktion des Browsers.

**v1.11.0 (2027-01-02)** — New window for trams: compare consists, put your own together from the vehicles on sale, and save them under a name. A tram line with no vehicles can now have its missing track repaired with "Build lines".

**v1.11.0（2027-01-02）** — トラムの編成を選ぶウィンドウを追加しました。編成を比べて選べるほか、販売中の車両で自分の編成を組み、名前を付けて保存できます。トラムが 0 台の路線でも、切れた線路を「路線を作る」で直せるようになりました。

# English

## Motivation

There are many lovely mods that plan bus and tram lines, but most of them decide the lines fully automatically. That is handy in its own way, but I wanted one that focuses on the fun of working out the lines yourself, so I made this mod.

## Problems it sets out to solve

- Unlike in real public transport, demand in TF3 is flat: it does not change with the time of day. Loop lines therefore do not work well, except at the very beginning.
- Real networks often run several lines along the same street and then have them branch off. In TF3, however, passengers choose a line first and then wait for it, and they often let a bus on another line go by, even if it arrives first and has free seats. Splitting the same number of vehicles between two lines therefore tends to make the wait longer (about twice as long in my tests). That is why this mod is built around lines that meet at a hub and overlap as little as possible.

## What it does

Plan a town's bus and tram network on one map, then build the stops, the lines and their vehicles from the same window.

## Quick start

1. Pick a town with no bus or tram lines yet, and build a road depot connected to its streets.
2. Press "Open the planner" in the town window. The map already shows stops that reach 80 % of the town's buildings. Press "Place stops".
3. Go to the Lines tab. At first, all stops are in one loop through the hub, run one way. In a small town with only one stop besides the hub, they start as an out-and-back line instead. Press "Build lines": one line is made, and buses are bought and start running.
4. This first line is enough while the town is small. Now the fun begins. A group is the set of stops that one line serves (a loop both ways makes two lines, one in each direction). Right-click a stop on the map and choose "New group with this stop", then right-click other stops to put them into that group. A loop left with only one stop besides the hub becomes an out-and-back line. Press "Build lines" again, and the lines follow your groups.

## How to use it

- Stops tab: choose a coverage target (60, 80 or 95 % of the town's buildings) and the planner spreads stops over the town to meet it. Press "Place stops" and they are placed in the game right away. You can also add stops yourself with "Add stops" and a click on a street, or click a stop to move it, or delete it from its right-click menu. Each section of a street, usually from one junction to the next, takes one stop. Stops already in the game can be moved and deleted too when no line uses them; they change when you press the button. Stops that only cargo lines use are excluded automatically. If there are other cargo stops you don't want for passengers, right-click them here and exclude them: they no longer count towards the coverage and disappear from the Lines tab too, which keeps things clear.
- Lines tab: plan lines around the hub, build them and buy their vehicles, all in one view. The hub is the one place in town where your lines meet and passengers change. The planner picks one to start with; to change it, right-click a stop and choose "Make this stop the hub". Right-click a stop on the map to start a new group with it or to move it to the selected group. "Also add to" adds it to the selected group and leaves it in its own, so the lines of both groups stop there. For each group, choose out-and-back, a one-way loop or a loop both ways, buses or trams, and whether it stops at the hub (you can also right-click the hub on the map for that). An out-and-back group becomes a one-way loop by itself when it gets a third stop (the hub counts); you can set it back. To name a group, press the pencil beside its name at the top left of the map: new lines you build from it get the name too, while lines already in the game keep theirs. Clear the name to go back to "Group 1" and so on. Drag stops in the list to change their order, and use Undo to take back changes to the plan. Pick the vehicle to buy below the "Build lines" button. Buses have a drop-down list of those you are running now, the most recently bought first, and those you added with "+". For trams, press the button that shows the chosen consist and choose in the "Tram consists" window. Of the two, buses and trams, the one the selected group buys from is highlighted.
- Adjusting the route: at the top left of the map, switch the selected group's Route to "Custom". You can then set how strongly it avoids corners, residential streets and U-turns in the hub: Off, Low, Medium or High. Trams can also prefer streets that already have track. The new route shows on the map at once, so you can compare before you decide.
- Running lines: press the occupancy button of a line's row to open its record: the average occupancy between each pair of stops and the average number of people waiting at each stop, both over the last 10 passes. The button itself shows the average occupancy of that record ("–" while the record shows no values, such as before the vehicles have gone round once); the average occupancy of the vehicles running now is in the tooltip of the vehicles button. Whether a line needs more vehicles, or should be split or merged, is hard to tell from the current waiting numbers and occupancy alone, so the averages show you how it has been doing. Buttons in the same row add or replace vehicles. Change a group and press "Build lines" again to rewrite its line.

## Good to know

- "Build lines" makes the lines of new groups and changes only those of the groups you have changed. The button shows how many are new and how many are rebuilt. Lines of other groups stay as they are, except where the planner shows "A better route is available" or "Track cut". If you change the hub, every group that stops at it counts as changed. Undo cannot take back lines that are already built.
- Open it with "Open the planner" in the town window, or with the button showing a bus and a tram in the bar at the bottom of the screen (it opens the town nearest the centre of the view).
- The line, vehicle and station windows have an "Open the planner" button too, for your bus and tram lines that stay inside one town and for a town's stops. In a line window, and in the window of a station with settings such as a bus station, it is in the row of buttons at the bottom of the window, beside the game's "Manage Line" or "Configure". In a vehicle window it is an icon in its row of buttons ("Open the planner" when you point at it), and so it is in a line or station window whose row has no room for the text. A window without that row, such as a road stop's, has it below the title. It opens the Lines tab with the line's group selected (from a vehicle with its line's vehicle list open, from a stop with its group's stop list open). The Line Manager has the same button, as an icon left of the auto-rename button (A+), while a single line the planner works with is selected. If the planner is already open on that town, your unbuilt changes and Undo stay, unless the line or stop was made after the planner was opened (then the town is read again, once).
- If you close the planner before pressing "Build lines", changes to your groups are lost. A group's name is kept once the group has a line in the game.
- Depots are not built for you. Buses need a road depot connected to the line by road. Trams need a tram depot in or near the town, also connected by road; the planner lays the track from it. Without a depot, the lines are made but no vehicles are bought. In a town with a tram depot, the first group starts as a tram group (you can switch it to buses).
- Unless you choose another, it buys copies of vehicles already running on your lines. Buses and trams are chosen separately. While no bus (or no tram) is running yet, it picks the newest tram consist you saved, or the newest bus you added with "+". If there is none, it picks the quietest one on sale. To use another bus, press the "+" beside the list, put it together in the game's vehicle store and buy it. It joins the list, and the vehicle you bought is sold right away. The "+" needs a road depot on the map.
- To use another tram, press the button that shows the chosen consist (under "Build lines"). In its window you compare the consists you saved and those in service by capacity, top speed, length and price, or put a new one together from the vehicles on sale and save it under a name. Nothing is bought there, so you need no depot and no money for it. Saved consists are kept in the savegame and can be chosen in every town.
- A stop that several existing lines share is in all of their groups.
- A train station is never the hub. In a town with no bus terminal and no stop near its station, the planner adds a stop to place on the street by the station and makes it the hub.
- The map shows passenger train stations, harbours and airports as small marks, to help you place stops near them. A yellow mark means the building is not connected to a road.
- Lines you change in the game while the planner is open show in the planner after a few seconds. If you have changes you have not built yet, the planner keeps them and says "Lines have changed" instead. Press "Reload" to read the lines from the game; this discards those changes. Stops you delete in the game leave the plan after a few seconds too; your other changes stay.
- A built "Custom" group is drawn along the route its lines really take. When the current settings give a better one, for example after the town got a new street, the group says "A better route is available". "Build lines" then updates the lines.
- If the depot is far from the line (2 km or more by default), the planner asks before it buys vehicles there. It names the depot, and "Show depot" moves the camera to it. You can change the distance to 1 or 5 km, or turn the question off, in the planner settings.
- The gear button at the right end of the row with the tabs opens the planner settings: how far away a depot must be before the planner asks, whether an out-and-back group becomes a one-way loop or stays out-and-back when it has three or more stops, and whether new one-way loops run clockwise or anticlockwise (a loop runs the other way when the chosen way is a detour). Changes apply at once and are kept in the savegame, for every town. Lines already built do not change.
- The planner also works with stops that only trams can use, such as the base game's Underground Stop. They go into tram groups only and cannot be the hub; you connect the ramps and the track down to an underground stop yourself.
- Tram-only stations outside the town, such as the light rail stations of the Ultimate Light Rail mod, work too, up to about 900 m past the area the planner looks at around the town (less when several such stations lie far out in different directions). Connect them to the town by road or tram track yourself, and give the trams a place to turn round past the last station. Lines over that mod's "Light Rail Track", which is a railway track, are not supported.
- New tram lines always use "Custom". Streets without track get it, with catenary from 1910 on (earlier if the chosen tram needs it).
- When a tram line stops at a hub that is a bus station without tram track, "Build lines" rebuilds the station with track.
- When the town grows and a road is extended past a dead end, trams that turned back there may stop. If the planner shows "Track cut", press "Build lines" to fix it, even on a line with no trams.
- Bus and tram lines that stay inside the town and run out-and-back or as a loop appear as groups, also those you made yourself. Changes to a group reach the game only when you press "Build lines" (removing a waypoint and changing a terminal or a colour take effect at once). Building a "Custom" group replaces waypoints you placed by hand.
- When you open the planner, a loop through the hub is set to start at the hub. The order around the loop and its route stay the same.
- Lines that leave the town, or that are neither out-and-back nor a loop, are only shown on the map and never changed.
- If you change a loop both ways to one way or out-and-back and press "Build lines", one of its two lines is deleted and its vehicles move to the other.
- When a loop is left with only two stops (the hub counts), it becomes out-and-back by itself. If it gets a third stop again before you press "Build lines" or close the planner, it is the same loop as before (one way or both ways).
- You can switch a group between bus and tram while its vehicles run. "Build lines" first tells you how many vehicles it will sell and buy, and the difference in price. It then swaps them one at a time, so the line is never left without vehicles. If the town has no tram depot, the question warns you.
- Vehicles on your lines are sold only when you press "Replace" and confirm, when you confirm a switch between bus and tram, or when you choose "Sell" in a vehicle's right-click menu. A bus bought with "+" is sold right away.
- Right-click a vehicle in a line's vehicle list to sell it, replace that one vehicle, or send it to the line of the selected group or of the newest group (to a loop both ways: the line with fewer vehicles).
- With [Age of Mobility](https://mod.io/g/transportfever3/m/age-of-mobility-rework) and its vehicle ageing on, vehicles that have reached their lifespan show their age in red in the vehicle list, and their line's row shows a red alert icon (its tooltip gives how many). The age's tooltip shows how much of the lifespan a vehicle has used and how long is left.

Languages: English, Japanese, German, Spanish, French, Italian, Korean, Dutch, Polish, Portuguese (Brazil), Russian, Chinese (Simplified and Traditional). Translation corrections are welcome (comment here or open an issue on GitHub).

License: MIT

---

# 日本語

**路線を決めるのはあなたです。プランナーは、その路線を地図に描き、まとめて作ります。**

- 町の停留所を、ハブを中心にグループに分けます。グループごとの経路が、すぐ地図に出ます。
- グループの「経路」を「カスタム」にすると、住宅街や曲がり角をどのくらい避けるかを選べます。
- 計画に納得したら「路線を作る」を押します。路線が作られ、車両も購入されます。

## Motivation

バス・トラム路線計画をする素敵なMODは多数あるのですが、その多くは全自動で路線が決定してしまいます。それはそれで便利なのですが、わたしは路線を自分で考えるのが好きなので、その楽しみにフォーカスしたものが欲しくなり、このMODを作りました。

## 解決したい課題

- 現実の公共交通網と違い、交通需要が時間に影響されず平坦になるTF3においてはループ路線はごく初期を除いてうまく機能しません。
- 現実の公共交通網では、同じ道に複数の路線を重ね、その先で分岐させることがよくあります。しかしTF3の乗客は、乗る路線を決めてから停留所で待ち、別の路線のバスが空席のある状態で先に来ても、見送ることがよくあります。そのため、同じ台数を2本の路線に分けると、待ち時間が長くなりがちです（試した範囲では約2倍）。そこで本MODは、路線をハブに集め、なるべく重ねない組み方を基本にしています。

## できること

町のバスとトラムの路線網を 1 枚の地図で計画し、同じウィンドウから停留所・路線・車両をまとめて用意できます。ゲームの中の名前は「バス・トラム路線プランナー」です。

## クイックスタート

1. バスやトラムの路線がまだ無い町を選び、町の道路につながる場所に道路車庫を建てます。
2. 町ウィンドウの「プランナーを開く」を押します。地図には、町の建物の 80% に届く停留所の案が出ています。「停留所を設置」を押します。
3. 「路線」タブに移ります。はじめは、全部の停留所が、ハブを通る 1 つの片回りループに入っています。ハブのほかに停留所が 1 つしかない小さな町では、ループでなく往復で始まります。「路線を作る」を押すと、路線が 1 本でき、バスが購入されて走り始めます。
4. 小さな町のうちは、この 1 本で足ります。ここからが本番です。グループは、1 つの路線にまとめる停留所の組です（両回りループは、右回りと左回りの 2 本になります）。地図の停留所を右クリックして「この停留所で新しいグループ」を選び、ほかの停留所も右クリックでそのグループに入れます。ハブのほかの停留所が 1 つだけになったループは、自動で往復に替わります。もう一度「路線を作る」を押すと、分けたとおりの路線になります。

## 使い方

- 停留所タブ: 目標カバー率（町の建物の 60・80・95%）に合わせて停留所を自動的に配分して配置ができます。「停留所を設置」を押すと、即座にゲーム内に停留所が配置されます。その前に、「停留所を追加」を押して道をクリックすると自分で停留所を追加できます。停留所はクリックすると移動でき、右クリックのメニューから削除できます。停留所は、道の 1 区間（ふつうは交差点から次の交差点まで）に 1 つ設置できます。設置済みの停留所も、路線が使っていなければ移動と削除ができます（ボタンを押したときに反映されます）。貨物路線だけが止まる停留所は自動で除外されます。ほかにも旅客路線として使用しない貨物用停留所があれば、右クリックしてこの画面で除外しておくのをおすすめします。カバー率から除外され、路線タブにも表示されなくなり混乱がなくなります。
- 路線タブ: ハブを中心とした路線の計画・敷設・車両購入が行えるビューです。ハブは、路線が集まる乗り換えの場所で、町に 1 つです。はじめは自動で選ばれていて、停留所を右クリックして「この停留所をハブにする」で替えられます。地図の停留所を右クリックすると、新規グループとして独立させるか、選択中のグループに移すことができます。「（グループ名）にも追加」を選ぶと、元のグループに残したまま選択中のグループにも入り、両方のグループの路線が停車するようになります。グループごとに、往復・片回りループ・両回りループ、バスかトラムか、ハブに停車するかを選べます（ハブに停車するかは、地図のハブの右クリックでも選べます）。往復のグループは、停留所がハブを含めて 3 つになると、自動で片回りループになります（往復に戻せます）。グループに名前を付けるには、地図の左上にあるグループの名前の横の鉛筆を押します。以後、このグループから新しく作る路線には、付けた名前が入ります（すでにある路線の名前は変わりません）。名前を空にすると「グループ 1」などに戻ります。停留所の順はドラッグで入れ替えられ、計画の変更は「もとに戻す」で戻せます。購入する車両は「路線を作る」ボタンの下で選択できます。バスはドロップダウンリストから選びます。リストには、ゲーム内であなたがいま走らせている編成が新しく購入した順に並び、「＋」で追加した編成も出ます。トラムは、選択中の編成を表示しているボタンを押して、「トラムの編成」のウィンドウで選びます。バスとトラムのうち、選択中のグループの購入に使う方が明るく表示されます。
- 経路の調整: 地図の左上にある「経路」を「カスタム」に切り替えると、選択中のグループについて、曲がり角・住宅街・ハブの U ターンをどれだけ避けるかを、無視・弱・中・強から選べます。トラムでは、線路のある道を優先することもできます。変更後の経路はすぐ地図に出るので、見比べながら決められます。
- 運行中の路線: 路線の行の乗車率の展開ボタンを押すと、停留所の間ごとの平均乗車率と、停留所ごとの平均待ち人数が、路線ごとに表示されます（どちらも直近 10 回の平均）。ボタンには、その記録の平均乗車率が出ます（記録に値が出ていないとき、たとえば車両が 1 周するまでは「–」）。いま走っている車両の平均乗車率は、車両のボタンのツールチップに出ます。車両を追加すべきなのか、路線自体を分離・統合すべきなのかは、今の待ち人数と乗車率だけでは判断が難しいため、過去の平均から状況を把握できるようにしています。車両の追加と入れ替えも、同じ行のボタンで行えます。グループを変更してもう一度「路線を作る」を押すと、路線が書き換わります。

## 知っておいてほしいこと

- 「路線を作る」を押すと、新しいグループの路線が作られ、変更したグループの路線だけが書き換わります。新規と作り直しの数は、押す前にボタンに出ます。ほかのグループの路線は、「経路を更新できます」か「線路が切れています」と出ているものを除き、そのままです。ハブを替えると、ハブに停車するグループはすべて変更したものとして扱われます。作ったあとの路線は、「もとに戻す」では戻せません。
- 町ウィンドウの「プランナーを開く」か、画面の下のバーにあるバスとトラムの絵のボタン（画面の中央にいちばん近い町が開きます）から開きます。
- 路線・車両・停留所のウィンドウにも「プランナーを開く」があります（1 つの町の中だけを走る自分のバスとトラムの路線と、町の停留所のとき）。路線ウィンドウと、バスターミナルなど設定のできる駅のウィンドウでは、ウィンドウの下のボタンの行（ゲームの「路線管理」「設定」の隣）にあります。車両ウィンドウでは、下のボタンの行に、アイコンだけで出ます（マウスを乗せると「プランナーを開く」）。路線・駅のウィンドウでも、行に字が入りきらないときはアイコンだけになります。道路停留所など、下のボタンの行が無いウィンドウでは、タイトルの下に出ます。押すと路線タブが開き、その路線のグループが選ばれます（車両からは、その路線の車両の一覧を、停留所からは、そのグループの停留所の一覧を開きます）。路線マネージャーでも、プランナーが扱える路線を 1 本だけ選んでいる間、「A+」（路線の自動改名）のボタンの左に、同じボタンがアイコンで出ます。その町のプランナーを開いているときは、まだ「路線を作る」を押していない変更と「もとに戻す」の履歴は残ります（プランナーを開いたあとにゲームで作った路線・停留所のときは、町を 1 回読み直すため残りません）。
- 「路線を作る」を押す前にプランナーを閉じると、グループ分けの変更は残りません。グループの名前は、そのグループの路線がゲームにあれば残ります。
- 車庫は建てません。バスには、路線と道路でつながった道路車庫が要ります。トラムには、町の中か近くに、路線と道路でつながったトラム車庫が要ります。車庫からの線路はプランナーが敷設します。車庫が無いと、路線だけができて車両は購入されません。トラム車庫のある町では、最初のグループがトラムになります（バスに切り替えられます）。
- 別の編成を選ばないかぎり、すでに自分の路線を走っている車両と同じ編成を購入します。バスとトラムは別々に選べます。その種類がまだ 1 台も走っていないときは、トラムなら保存した編成、バスなら「＋」で追加した編成のうち、いちばん新しいものを選びます。どちらも無ければ、購入できる中で騒音がいちばん低い車両を選びます。ほかのバスにしたいときは、一覧の横の「＋」を押し、ゲームの車両の購入ウィンドウで選んで購入します。一覧に追加され、購入した車両はすぐに売却されます。「＋」を使うには、道路車庫が地図のどこかに必要です。
- ほかのトラムにしたいときは、「路線を作る」の下の、選択中の編成を表示しているボタンを押します。開いたウィンドウで、保存した編成と走行中の編成を、定員・最高速度・長さ・価格で比べて選べます。販売中の車両で新しい編成を組み、名前を付けて保存することもできます。ここでは何も購入しないので、車庫もお金も要りません。保存した編成はセーブに残り、どの町でも選べます。
- 複数の既存路線が止まる停留所は、そのすべてのグループに入ります。
- 鉄道駅はハブになりません。バスターミナルが無く、駅の近くに停留所も無い町では、駅前の道路に設置予定の停留所を 1 つ追加して、それをハブにします。
- 地図には、旅客の鉄道駅・港・空港が小さい印で出ます。近くに停留所を設置するときの目安になります。黄色の印は、建物が道路につながっていないことを示します。
- プランナーを開いている間にゲームで路線を変えると、数秒でプランナーにも反映されます。プランナーに作成前の変更があるときは、その変更を残したまま「路線が変更されています」と表示します。「読み直す」を押すと、ゲームの路線を読み直し、作成前の変更は消えます。ゲームで撤去した停留所も、数秒で計画から消えます（ほかの変更は残ります）。
- 作成済みの「カスタム」のグループは、路線が実際に走る経路で地図に描かれます。町に新しい道ができたときなど、今の設定でより良い経路があると、「経路を更新できます」と出ます。「路線を作る」を押すと、路線が更新されます。
- 車庫が路線から遠いとき（初期設定では 2 km 以上）は、その車庫で車両を購入してよいかを、購入の前に確認します。確認には車庫の名前が出て、「車庫を見る」を押すとカメラがそこへ動きます。距離は「プランナーの設定」で 1 km・5 km にも変えられ、「なし」にすると確認しません。
- タブの行の右端にある歯車のボタンを押すと、「プランナーの設定」が開きます。遠い車庫を確認する距離、停留所が 3 つ以上になった往復のグループを片回りループにするか往復のままにするか、新しく作る片回りループの向き（右回り・左回り。遠回りになるときは逆向きにします）を選べます。変更はすぐ反映され、すべての町に共通で、セーブに保存されます。作成済みの路線は変わりません。
- トラムだけが止まれる停留所（バニラの地下停留所など）もプランナーで扱えます。追加できるのはトラムのグループだけで、ハブにはできません。地下停留所への斜面と線路は自分でつなぎます。
- 町の外にある、トラムだけが止まれる駅（MOD「Ultimate Light Rail」の駅など）も使えます。届くのは、プランナーが調べる町の周辺の範囲から、さらに約 900 m までです（遠い駅が別々の方向にいくつもあると、届く距離が短くなることがあります）。町から駅までは、道路かトラム線路を自分でつないでください。終点の駅の先には、トラムが折り返せる場所も用意してください。この MOD の「Light Rail Track」（列車用の線路）を通る路線には対応していません。
- 新しいトラムの路線は、いつも「カスタム」です。線路が無い道には線路を敷設し、1910 年からは架線も付けます（それより前は、選んだトラムに要るときだけ）。
- トラムの路線がハブのバスターミナルに止まるとき、そこにトラム線路が無ければ、「路線を作る」でターミナルを作り直して線路を敷設します。
- 町が育って行き止まりの先に道が延びると、そこで折り返していたトラムが止まることがあります。プランナーに「線路が切れています」と出たら、「路線を作る」を押すと直ります（トラムが 0 台の路線でも直せます）。
- 町の中だけを走るバスとトラムの路線は、往復かループなら、自分で作ったものもグループとして表示します。グループを変えても、「路線を作る」を押すまでゲームの路線は変わりません（通過点の削除と、ターミナルや色の変更は、すぐ反映されます）。「カスタム」のグループを作ると、手で設置した通過点は置き換わります。
- プランナーを開くと、ハブを通るループは、ハブから始まる並びにそろえます。回る順と通る道は変わりません。
- 町の外へ出る路線と、往復でもループでもない路線は、地図に表示するだけで変えません。
- 両回りループを片回りか往復に替えて「路線を作る」を押すと、2 本のうち 1 本が削除され、車両は残る路線に移ります。
- ループの停留所がハブを含めて 2 つに減ると、自動で往復に替わります。「路線を作る」を押すかプランナーを閉じる前に 3 つ以上に戻すと、元のループ（片回り・両回り）に戻ります。
- 車両が走っているグループも、バスとトラムを切り替えられます。「路線を作る」を押すと、売却と購入の台数と差額を先に確認します。そのあと 1 台ずつ入れ替えるので、路線に車両が無くなることはありません。町にトラム車庫が無いときは、確認のダイアログに注意が表示されます。
- 路線の車両を売却するのは、「入れ替え」を押して確認したとき、バスとトラムの切り替えを確認したとき、車両の右クリックのメニューで「売却する」を選んだときだけです。「＋」で購入したバスは、すぐに売却されます。
- 路線の車両の一覧で車両を右クリックすると、その車両の売却、その 1 台の買い替え、選択中のグループか新しく作成したグループの路線へ送る、が選べます（両回りループへは、車両の少ない方の路線へ送ります）。
- [Age of Mobility](https://mod.io/g/transportfever3/m/age-of-mobility-rework) が入っていて、車両の経年劣化がオンのゲームでは、耐用期限に達した車両の年数が車両の一覧で赤くなり、その路線の行に赤い警告のアイコンが出ます（ツールチップに台数）。年数のツールチップには、耐用期限のうちどれだけ使ったかと、残りの期間が出ます。

対応言語：英語・日本語・ドイツ語・スペイン語・フランス語・イタリア語・韓国語・オランダ語・ポーランド語・ポルトガル語（ブラジル）・ロシア語・中国語（簡体字・繁体字）。訳の直しの提案を歓迎します（このページのコメントか、GitHub の issue へ）。

ライセンス：MIT
