# 版の番号と release の手順

## 版の番号

- 置き場所は、リポジトリの直下の `VERSION` の1か所（1行、`0.1.0`）。書式は semver の `MAJOR.MINOR.PATCH`（先頭の 0 なし、接尾辞なし、MINOR と PATCH は 99 まで）。
- 手で書き換えない。`tools/release.py` が上げる。
- `mod.json` の `revision`（整数）は版から決まる: `MAJOR * 10000 + MINOR * 100 + PATCH`（0.1.0 → 100、1.0.0 → 10000、1.2.3 → 10203）。`tools/release.py` が `VERSION` と一緒に書き換える。版の順に増えるので、`tools/stage.py` の「アップロード済みより大きい revision」の確認と合う。
- `tests/test_release.py` が、次のときに落ちる。
  - `mod.json` の revision が `VERSION` から決まる値と違う。
  - `CHANGELOG.md` の一番新しい版の節が `VERSION` と違う（手で版を上げた）。最初の release の前は版の節が無いので、比べない。
  - `CHANGELOG.md` に `## [Unreleased]` の節が無い。
- `VERSION` は zip に入らない。この MOD は版を画面にもログにも出さないので、ゲームの中で版を使う所は無い。ゲームに届くのは `mod.json` の revision だけ。

### どの部分を上げるか

| 上げる所 | いつ |
|---|---|
| PATCH | 不具合の修正、文の直し。動き方は変えない |
| MINOR | 機能の追加、表示する場面や中身の調整 |
| MAJOR | 表示の出し方（キー、出る場面）が大きく変わるとき |

## CHANGELOG.md

英語、[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) の形。変更は `## [Unreleased]` の下に `### Added` / `### Changed` / `### Fixed` / `### Removed` の見出しで、変更をコミットするときに書きためる。release のときに `tools/release.py` が `## [Unreleased]` を `## [X.Y.Z] - YYYY-MM-DD` にし、その上に空の `## [Unreleased]` を作る。その版の節が、そのまま GitHub の release の本文になる。

公開するリポジトリに入る文なので、手元のパスや内部の道具の名前は書かない。

`CHANGELOG.md` は zip に入れない。ゲームの MOD の検証は `.md` を「PC/Mac/Linux でだけ許す（コンソールでは使えなくなる）」拡張子の並びに入れているように見えるため（`tools/package.py` の注記）。変更は GitHub の release と mod.io の変更の欄で伝える。

## tools/release.py

前提: 作業ツリーがコミット済み、`master`（`--branch` で変更）を checkout している、`luajit` と、GitHub に出すなら `gh` がある。

**ゲームが読んでいるフォルダ（`local/mods/` の下）では走らせない。** release はファイルを書き換え、`dist/` を作る。ゲームの起動中に MOD のフォルダが変わるとゲームが落ちることがある。release は開発用の clone で行い、`local/mods/` へはゲームを止めてから取り込む。コミットの作者は git の設定か `GIT_AUTHOR_*` / `GIT_COMMITTER_*`（この道具は何も設定しない）。

```sh
python3 tools/release.py 1.0.1 --dry-run      # 試す（何も書かない）
python3 tools/release.py 1.0.1                # 番号の指定
python3 tools/release.py patch|minor|major    # 今の版から上げる
python3 tools/release.py ... --local-only     # タグと zip まで（GitHub には出さない）
python3 tools/release.py --github-only        # HEAD のタグの push と GitHub release だけ
```

すること:

1. 確認: 作業ツリー、枝、新しい版（今の版以上で、どのタグ `v*` よりも上。今の版と同じ番号は、そのタグが無いときだけ = 最初の release）、`## [Unreleased]` に中身がある。
2. `VERSION`・`mod.json` の revision・`CHANGELOG.md` を書き、`tools/package.py` と同じ確認（JSON、表紙、Lua のテスト、道具のテスト）をする。落ちたら書いたファイルを全部戻して止まる。
3. コミット `Release vX.Y.Z` と、注釈付きタグ `vX.Y.Z`。
4. `dist/hummer_bus_hub_planner-vX.Y.Z.zip`（`tools/package.py` と同じ中身。直下にファイル）。
5. リモート `github`（`--remote` で変更）があれば: `git push github HEAD:refs/heads/master`、`git push github refs/tags/vX.Y.Z`、`gh release create vX.Y.Z <zip> --verify-tag --repo <owner/name> --title "Bus & Tram Hub Planner vX.Y.Z" --notes <その版の節>`。
   - リモートは SSH で付ける: `git remote add github git@github.com:hummer98/tpf3-bus-hub-planner.git`。
   - 既定が `origin` でないのは、開発用の clone の `origin` が `local/mods/` のコピーを指しているため。
   - push するのはその版のタグだけ。`git push --tags` は使わない（古い履歴のタグを出さないため）。
   - リモートが無いとき、または `--local-only` のときは、zip まで作って止まり、しなかったコマンドを出す。あとで HEAD がタグのコミットにある状態で `--github-only` を走らせると、zip を作り直してタグの push と release だけをする。
   - リモートがあって `gh` が無いときは、何も書く前に止まる。
   - コミットの後にタグが作れなかったときは、出てくる `git tag -a …` を手で実行し、`--github-only` で続ける。
   - タグの後の push か `gh` が失敗したとき（GitHub の master が先に進んでいた、ログインが切れていた等）は、原因を直し、HEAD がタグのコミットにある状態で `--github-only` を走らせる（タグの push と release）。枝は `git push github HEAD:master` で出す。同じ版で cut し直すと、タグがあるので止まる。
   - release の本文では、`CHANGELOG.md` の折り返した行を項目ごとに1行につなげる（GitHub の release の本文は、改行を改行のまま出すことがあるため）。mod.io の変更の欄には `--dry-run` の `notes:` の後の文を写す。

## 最初の release（1.0.0）

### 先に、開発の履歴を含まない `master` を作る

開発の履歴には、公開しない内部のメモ（手元のパス、会話の引用など）が入っている。GitHub には開発の履歴を出さず、今の中身だけの親の無いコミット 1 つと、`tools/release.py` が作る `Release v1.0.0` の 2 つだけを出す。`tools/release.py` は `master` でしか動かない（`--branch` で替えられるが、その枝の名前で GitHub に出る）ので、まとめた枝を `master` にする。

開発用の clone で、出す中身を全部 `master` に入れ、作業ツリーがコミット済みの状態から始める。`master` をほかの worktree で checkout していると、枝の付け替えが断られる。

```sh
git tag local-history-before-publish master     # 開発の履歴は手元のタグに残す
git checkout --orphan publish master            # 親の無い枝。中身は master のまま
git commit -m "Bus & Tram Hub Planner"          # 作者は公開する名義（hummer）にする
git diff --stat local-history-before-publish publish    # 何も出ないこと（中身が同じ）
git branch -M publish master                    # まとめた枝を master にする
git log --format='%h %an <%ae> %s' master       # 1 行だけで、名義が正しいこと
```

- タグ `local-history-before-publish` と、まとめる前から続く枝（開発の枝）は push しない。push すると開発の履歴が全部出る。`git push --tags`・`--all`・`--mirror` は使わない。
- push の前に、`git log --oneline <出す枝>` でコミットの数を見る。まとめた直後は 1、`Release v1.0.0` のあとは 2。`tools/release.py 1.0.0` は `github` のリモートがあるとコミットのあとすぐ push するので、間で数を見るには `--local-only` で作り、2 つだけなのを見てから `git push github HEAD:refs/heads/master` と `python3 tools/release.py --github-only` で出す。
- まとめた `master` は前の `master` とつながらないので、`local/mods/` のコピーでは `git pull --ff-only` が通らない。1 回だけ切り替える: ゲームを止め、未コミットの変更が無いことを確認してから、`git fetch <開発用の clone> master` と `git reset --hard FETCH_HEAD`（または clone し直す）。
- 次の版からも、まとめた側の `master` で出す。新しい作業の枝は、まとめた `master` から切る。まとめる前の枝に残った変更は、merge せず（古い履歴がつながる）、`git cherry-pick` で移す。

### 版を出す

- 名義は、`git config` に保存せず、公開する名義を環境変数 `GIT_AUTHOR_NAME`・`GIT_AUTHOR_EMAIL`・`GIT_COMMITTER_NAME`・`GIT_COMMITTER_EMAIL` で渡す。上の `git commit` にも、`tools/release.py`（コミットとタグを作る）にも同じものを付ける。ここで使うメールアドレスは、公開の履歴に出る。
- 開発中の `VERSION` は 0.1.0（`mod.json` の revision 100）。最初の公開は `python3 tools/release.py 1.0.0`（上のとおり、先に `--local-only`）で出し、`VERSION` を 1.0.0、revision を 10000 にする（ほかの公開済みの MOD と同じく、最初の公開を 1.0.0 にする）。
- 前に `_metadata/0.png`（1920x1080 の表紙）を入れる。無いと `tools/package.py` の確認で止まる（`--dry-run` は確認を走らせないので通る）。
- mod.io のページの説明は `docs/modio_description.md` を使う。

## 更新（1.0.1 など）

1. 変更をコミットするときに、`CHANGELOG.md` の `## [Unreleased]` に書いておく。
2. 開発用の clone で出す。
   ```sh
   python3 tools/release.py patch --dry-run
   python3 tools/release.py patch          # または minor / major / X.Y.Z
   ```
3. ゲームを止めて、`local/mods/` のコピーへ `git pull --ff-only <開発用の clone> master`（1.0.0 のときに、まとめた `master` へ切り替えてあること）。
4. `python3 tools/stage.py`（`--first-upload` は付けない）。ステージングのコピーにある `_metadata/mod.io_fileid.txt` を残したまま入れ替える。
   - `stage.py` は、`mod.json` の revision がアップロード済みのもの（ステージングのコピーの `mod.json`）より大きいことを求める。revision は版から決まるので、release を出せば必ず上がる。逆に、release を出さずに直したものは revision が同じなので止まる。文の直しだけでも、mod.io に上げるなら patch を出す。
   - `--keep-revision` は、revision を上げずに mod.io のデータだけを上げ直すとき（同じ版の上げ直し）に限る。
   - `mod.io_fileid.txt` が無いと止まる（2つ目のページができるのを防ぐため）。
5. ゲームの中で MOD hub > My mods > この MOD > Revalidate、変更の欄にその版の節（`--github-only --dry-run` の `notes:` の後の文）を写し、Update。
6. 名前・要約・説明文が変わったら、Update の後に mod.io の Web のページで反映されたかを確認し、違えば Web のページで直す（ゲーム内の Update で mod.io の名前まで変わるかは、まだ確認していない）。

## mod.io の MOD ID の控え
- MOD ID: 6598748（https://mod.io/g/transportfever3/m/bus-tram-hub-planner 、2026-12-17 に 1.0.0 で最初のアップロード）。
- ゲームは、これを `local/staging_area/hummer_bus_hub_planner_1/_metadata/mod.io_fileid.txt` に書く（名前は fileid でも、中身は MOD ID）。`stage.py` が置き直しのたびに引き継ぐ。リポジトリには入れない（zip の `_metadata/` に入ってしまうため）。
- ステージングのコピーが消えたときは、`stage.py --first-upload` で置き直してから、上の番号だけを書いた `mod.io_fileid.txt` をそこへ戻す。戻さずにアップロードすると、mod.io に2つ目のページができる。
