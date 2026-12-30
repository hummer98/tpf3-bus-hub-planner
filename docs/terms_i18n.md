# BHP の語の訳の表

BHP だけの語（ゲームの `base.mo` に無い語）を、言語ごとに 1 つの訳に決める。ゲームにある語（路線・停留所・車庫など）はここに書かず、その言語の `base.mo` の訳に合わせる（`python3 tools/i18n_terms.py <言語> <語>`）。訳を決めたら、その言語の列を埋める。使い方は [i18n.md](i18n.md)。

| en | ja | de | es | fr | it | ko | nl | pl | pt_BR | ru | zh_CN | zh_TW | 使う所（キー） |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Hub | ハブ | Hub | Nodo | Pôle | Hub | 허브 | Hub | Węzeł | Hub | Узел | 枢纽 | 樞紐 | BHP_HUB、BHP_DID_HUB、BHP_MENU_HUB ほか |
| Group | グループ | Gruppe | Grupo | Groupe | Gruppo | 그룹 | Groep | Grupa | Grupo | Группа | 组 | 群組 | BHP_GROUP_NAME、BHP_MENU_JOIN ほか |
| Out-and-back | 往復 | Pendel | Ida y vuelta | Aller-retour | Navetta | 왕복 | Heen en terug | Wahadło | Ida e volta | Челнок | 往返 | 往返 | BHP_KIND_P2P、BHP_DID_P2P |
| 1-way loop（ボタン） | 片回り | 1 Richtung | 1 sentido | 1 sens | Anello 1 senso | 단방향 | 1 richting | 1 kierunek | Circular 1 sentido | 1 направление | 单向环线 | 單向環線 | BHP_SEC_KIND_LOOP1 |
| 2-way loop（ボタン） | 両回り | 2 Richtungen | 2 sentidos | 2 sens | Anello 2 sensi | 양방향 | 2 richtingen | 2 kierunki | Circular 2 sentidos | 2 направления | 双向环线 | 雙向環線 | BHP_SEC_KIND_LOOP |
| Loop (one way)（名前） | 片回りループ | Ring (eine Richtung) | Circular (un sentido) | Boucle (un sens) | Anello (un senso) | 단방향 순환 | Lus (één richting) | Pętla (jeden kierunek) | Circular (um sentido) | Кольцо (одно направление) | 单向环线 | 單向環線 | BHP_KIND_LOOP1、BHP_DID_LOOP1 |
| Loop (both ways)（名前） | 両回りループ | Ring (beide Richtungen) | Circular (dos sentidos) | Boucle (deux sens) | Anello (due sensi) | 양방향 순환 | Lus (beide richtingen) | Pętla (oba kierunki) | Circular (dois sentidos) | Кольцо (оба направления) | 双向环线 | 雙向環線 | BHP_KIND_LOOP、BHP_DID_LOOP |
| Default（経路） | 標準 | Standard | Estándar（ruta） | Standard（tracé） | Standard | 기본 | Standaard | Domyślna | Padrão | Обычная（трасса） | 默认 | 預設 | BHP_ROUTE_VANILLA |
| Custom（経路） | カスタム | Angepasst | Propia（ruta） | Sur mesure（tracé） | Personalizzato | 커스텀 | Aangepast | Własna | Personalizada | Своя（трасса） | 自定义 | 自訂 | BHP_ROUTE_BHP、BHP_ROUTE_AUTO_CUSTOM、BHP_NOTRACK_STD ほか |
| Exclude / Excluded | 除外 | ausschliessen / Ausgeschlossen | excluir / Excluida | exclure / Exclu | escludere / Esclusa | 제외 | uitsluiten / Uitgesloten | skreślić / Skreślony | excluir / Excluída | исключить / Исключена | 排除 | 排除 | BHP_MENU_EXCLUDE、BHP_TAG_EXCLUDED、BHP_LEG_EXCLUDED ほか |
| Existing（凡例） | 既存 | Bestehend | Existente | Existant（文の中は existant） | Esistente | 기존 | Bestaand | Istniejący | Existente | Существующая | 现有 | 現有 | BHP_LEG_EXISTING（de の文の中は bestehend） |
| {pct}% plan | {pct}% 案 | Plan {pct}% | Plan {pct}% | Plan {pct}% | piano al {pct}% | {pct}% 안 | Plan {pct}% | Plan {pct}% | plano de {pct}% | План {pct}% | {pct}%方案 | {pct}%方案 | BHP_DID_OPTION、BHP_TIP_OPTION |
| CW / CCW | 右回り / 左回り | Uhrzeigersinn / Gegenuhrzeigersinn | Sentido horario / Sentido antihorario | Sens horaire / Sens antihoraire | Senso orario / Senso antiorario（行の名前は orario / antiorario） | 시계 방향 / 반시계 방향 | Rechtsom / Linksom | Zgodnie z zegarem / Przeciwnie do zegara（長い形は zgodnie z ruchem wskazówek zegara / przeciwnie do ruchu wskazówek zegara） | Horário / Anti-horário（行の名前は horário / anti-horário） | По часовой / Против часовой | 顺时针 / 逆时针 | 順時針 / 逆時針 | BHP_SEC_DIR_*、BHP_LINE_NAME_C*W |
| Turn（運行記録の折り返し） | 折り返し | Wende | Giro en U | Demi-tour | Inversione | 회차 | Keren | Zawracanie | Retorno | Разворот | 折返 | 折返 | BHP_REC_TURN（es は BHP_W_HUB も Giro en U） |
| Build lines | 路線を作る | Linien bauen | Construir líneas | Construire les lignes | Crea linee | 노선 만들기 | Lijnen bouwen | Zbuduj linie | Criar linhas | Построить маршруты | 建造线路 | 建造路線 | BHP_BUILD*、BHP_TIP_BUILD_FIRST ほか |
| Add one | 1 編成増やす | Hinzufügen | Añadir | Ajouter | Aggiungi uno | 하나 추가 | Toevoegen | Dodaj | Adicionar um | Добавить | 增加一辆 | 增加一輛 | BHP_TIP_ADD、BHP_WHY_NODEPOT ほか |
| planner | プランナー | Planer | planificador | planificateur | planner | 플래너 | planner | planer | planejador | планировщик | 规划器 | 規劃工具 | BHP_OPEN、BHP_OPEN_FAILED、BHP_SET_TRACE_LOG_TIP |
| tram-only stop | トラム専用の停留所 | reine Tramhaltestelle | parada solo para tranvías | arrêt réservé aux tramways | fermata solo per tram | 전차 전용 역 | halte alleen voor trams | przystanek tylko dla tramwajów | parada só para bondes | остановка только для трамваев | 有轨电车专用站点 | 輕軌專用站牌 | BHP_JOIN_TRAMONLY_SWITCH、BHP_SWITCH_STOP_TRAMONLY、BHP_TIP_MODE_TRAMONLY |
