# Quint モデルの形式

spec の技術設計を Quint で書き、`quint test`・`quint run`・`quint verify --backend tlc` で検査する。

出力先は 2 つ。

- `spec/formal/{domain}.qnt`: 1 つのドメインのエンティティ・値オブジェクト・状態・振る舞い。ファイル名は `spec/domains/{domain}.md` と揃える
- `spec/formal/{flow}.qnt`: 複数のユースケース・ジョブをまたぐもの。`spec/flows/index.md` の動的フローと、ユースケースの並行実行。`{flow}` は、フロー名か、並行に実行するユースケース名を小文字始まりにしたもの。ドメインのファイルと同じ名前になるときは、末尾に `Flow` を付ける

## 構成

1 ファイルに、spec を写すモジュールを 1 つ置く。定数を決めたインスタンスのモジュールも同じファイルに置く。

- spec を写すモジュールは、検査の大きさ（実行の数・ID の集合）を `const` で受け取る
- インスタンスのモジュールは `import {module}(CONST = 値).*` で大きさを決める。検査では `--main` でインスタンスを選ぶ
- spec の解釈が分かれる箇所も `const` にし、解釈ごとにインスタンスを分ける

各要素の直前のコメントに、出典（spec のファイルと節）を書く。モデルの読みは、このコメントで要素を spec に辿る。

## spec からの写し方

| spec の要素 | Quint |
| --- | --- |
| エンティティ・値オブジェクト | `type`（レコード）。等価性が値で決まる値オブジェクトは、そのままレコードの等価性になる |
| 状態の直和型 | 直和型の `type`。状態ごとのデータはコンストラクタに持たせる（`Accepted(MemberId)`）。データと状態の対応は型が保証する |
| 他の集約への ID 参照 | ID の型。相手の中身はモデルにしない |
| ポートが保持するデータ | `var`。ドメインの語彙で、ポートの契約が区別する分だけを持つ |
| 振る舞い | `action`。事前条件と、すべての `var` の次の値を書く。変わらない `var` も `x' = x` と書く |
| 生成 | `action`。初期状態は空にする。生成を初期状態に書くと、後から生まれるインスタンスに効く規則が検査の外に出る |
| 不変条件 | `invariant`。`init` や `action` の事前条件に書かない |
| 終端から出ない | 最初に終端に入ったときの状態を記録する履歴の `var` と、それが今の状態と一致する `invariant`。記録は 1 回だけにし、上書きしない |
| ユースケースの実行 | 実行ごとの進み具合（`pc`）と、ポートの呼び出しごとの `action` |
| ジョブ・トリガー | `action`。spec が実行を約束するなら、`temporal` で公平性を仮定する（「性質」） |
| 利用者の操作 | `action`。公平性を仮定しない（利用者は操作しないこともある） |
| ドメインイベント | 発行済みのイベントの集合か列の `var` と、消費者の `action` |
| testcases の例 | `run {name}Test`。`init.then(...)` で前提と操作を並べ、`.expect(...)` か `.fail()` で結果を確かめる |

## 原子性と順序

1 つの `action` にまとめてよいのは、次の 2 つだけ。

- ポートメソッドの呼び出し 1 回
- 1 つの UnitOfWork のスコープの中の書き込み。コミットの `action` 1 つにまとめる

UnitOfWork の契約が約束するのは、スコープの中の書き込みが全部反映されるか、1 つも反映されないかだけ。ほかの実行が間に割り込まないこと（分離）は約束しない。スコープの中の読みは、コミットとは別の `action` にする。読みとコミットを 1 つにまとめてよいのは、spec が分離を定めているときだけで、その記述を出典に引用する。

「事前に検索して無ければ保存」の検索と保存は、UnitOfWork で囲んであっても 2 つの `action` にする。1 つにまとめると、2 つの実行がどちらも「無い」と読んでから保存する列がモデルから消える。

ユースケースの中の呼び出し順は spec に無い。データ依存が強制する順序（読んだ値を使う書き込みは読みの後）だけを `pc` で固定する。データ依存の根拠にしてよいのは、次の 2 つ。

- 振る舞いとポートメソッドのシグネチャ。前の呼び出しの戻り値を引数に取る呼び出しは、その後に置く
- testcases が定める、途中で止まったときに残る状態。残る書き込みは、残らない書き込みより前に置く

残りは `any` で非決定的に並べる。

`step` は、実行の選択（`nondet`）と、その実行が進める `action` の `any` で書く。実行を進める部分には `progress` のように名前を付け、デッドロックの性質から参照する。全実行が終わった後は、何も変えない `terminating` だけが可能になるようにする。

## ポートの契約の写し方

| 契約 | 写し方 |
| --- | --- |
| ポートが一意性を担保する | 保存の `action` の中で重複を調べ、重複なら書かずに `Conflict` に進める |
| 呼び出し側が事前に確認する | 確認と保存を別の `action` にする |
| 楽観ロック | 集約に version を持たせ、読んだ version と保存時の version が違えば `Conflict` に進める |
| read-your-writes | 読み取りの `action` が最新の値を読む |
| 遅延を許す可視性 | 過去の値の列を `var` に持ち、読み取りの `action` がそのどれかを `nondet` で読む |
| 途中で止まる | 書き込みの `action` の間に、実行を止める `crash` を置く。UnitOfWork のスコープの書き込みは 1 つの `action` なので、その途中では止まらない |

## 性質

| 種類 | 書き方 | 検査 |
| --- | --- | --- |
| 安全性 | `invariant` | `quint verify --backend tlc --invariant {name}` |
| デッドロックしない（安全性） | `invariant {name} = {全実行が終わっている} or enabled(progress)` | `quint verify --backend tlc --invariant {name}` |
| 到達可能性 | `observation` | `quint verify --backend tlc --no-invariant --search-observations` |
| 活性 | `temporal {name} = {fairness} implies eventually(...)`、または `leadsTo` | `quint verify --backend tlc --no-invariant --temporal {name}` |

Quint から動かす TLC は、どの `action` も可能でない状態を違反として報告しない。デッドロックは `invariant` に書いて検査する。`enabled` を含む `invariant` は TLC でだけ評価でき、`quint run` はエラーにする。

`--invariant` を付けない `quint verify` は、`--main` のモジュールの `invariant` をすべて検査する。`--temporal` や `--search-observations` を付けても同じで、どれかの `invariant` に違反があると、活性と到達可能性の結果が出ない。活性と到達可能性は `--no-invariant` を付けて検査する。

TLC は最初の違反で止まる。安全性は `--invariant {name}` で 1 つずつ検査する。まとめて検査して違反が出たら、残りの性質を 1 つずつ検査し直す。検査し直さない性質は未了にする。

### 公平性

活性の性質は、仮定する公平性を性質の中に `implies` で書く。公平性は `action` ごと・実行ごとに `weakFair(a, (vars))` で付ける。`step` 全体に付けると、利用者の操作にも公平性が付き、1 つの実行が飢える列も消えない。仮定した公平性は、台帳の性質の一文に書く。

「どの状態からも終端に辿り着ける」は、公平性を仮定した活性として書く。公平性を仮定しない `eventually` は、どの `action` も起きないまま止まる列で必ず破れる。

弱公平性が進めるのは、可能なままでいる `action` だけ。可能になったり不可能になったりする `action`（競合のたびにやり直す保存、相手を待つ処理）は、弱公平性の下でもいつまでも成功しない列が残る。

- spec がその成功を約束していなければ、公平性を強めない。成功しない列は反例として扱う
- spec が約束していれば、その記述を出典に引用し、`strongFair(a, (vars))` を使う

## 空振りの確認

| 確かめること | 方法 |
| --- | --- |
| 各 `action` が起きる | `init` からその `action` に至る `run {name}Test`。例の再現のテストで足りるなら、それを兼ねる |
| 各状態・分岐に到達する | 状態ごと・分岐ごとの `observation` と `--search-observations` |
| 性質に違反が出うる | 性質が防ぐ誤りを模した変異のモデルを `{scratchpad}` にコピーして作り、同じ検査で違反が出ることを確かめる |
| 含意の前提に到達する | 前提を `observation` にする |
| 公平性が強すぎない | 公平性の式が名指す `action` を、実行を約束する spec の記述に 1 つずつ辿る。利用者の操作を含めない |

変異は、モデルの書きまちがいも見つける。たとえば、終端から出ない性質の履歴の `var` を毎回上書きすると、性質は何をしても成り立つ。revoke のガードを外した変異で違反が出ないことから、この誤りが見つかる。

活性の性質の変異は、モデルの遷移に入れる。出口の遷移を消す、終端に進む分岐をやり直しに変えるなど。公平性を外す変異は使わない。初期状態で成り立たない `eventually` は、公平性を外せばどのモデルでも破れる。

## 検査の大きさ

検査の大きさは、インスタンスの定数（実行の数・ID の集合）で決まる。下限は次のとおり。

- 並行性の性質は、性質が数える上限 + 1 個の実行を置く。「1 つまで」なら 2 つ、「2 つまで」なら 3 つ
- 楽観ロックは、同じ集約への更新を 2 つ以上置く
- ID の集合は、性質が区別する数 + 1 にする
- 3 つ以上の実行が関わる誤り（読みを挟んだ更新の消失、削除して作り直す列）を防ぐ性質は、その誤りに要る数の実行を置く

下限を満たす大きさが足りているとは限らない。その大きさで性質の変異に違反が出ることを、足りている根拠にする。違反が出なければ、大きさを上げる。

`quint verify --backend tlc` が予算の時間に収まらないときは、`quint run`（ランダム実行）で反例を探す。結果は「{サンプル数} 本・{ステップ数} ステップのランダム実行で反例なし」と書き、「この大きさで反例なし」とは区別する。この性質は未了のまま残す。

## 例: ドメインのモデル

`spec/formal/invitation.qnt`

```quint
// spec/domains/invitation.md エンティティ Invitation
module invitation {
  type InvitationId = str
  type MemberId = str
  // 状態の直和型。受諾者は accepted のときだけ持つ
  type Status =
    | Pending
    | Accepted(MemberId)
    | Revoked

  const IDS: Set[InvitationId]
  const MEMBERS: Set[MemberId]

  // 生成済みの招待
  var invitations: InvitationId -> Status
  // 履歴: 最初に終端に入ったときの状態。上書きしない
  var ended: InvitationId -> Status

  def recordEnd(id, s) = if (ended.keys().contains(id)) ended else ended.put(id, s)

  action init = all { invitations' = Map(), ended' = Map() }

  // 生成条件: 招待は pending で作られる
  action create(id) = all {
    not(invitations.keys().contains(id)),
    invitations' = invitations.put(id, Pending),
    ended' = ended,
  }

  // 振る舞い accept
  action accept(id, m) = all {
    invitations.keys().contains(id),
    invitations.get(id) == Pending,
    invitations' = invitations.set(id, Accepted(m)),
    ended' = recordEnd(id, Accepted(m)),
  }

  // 振る舞い revoke
  action revoke(id) = all {
    invitations.keys().contains(id),
    invitations.get(id) == Pending,
    invitations' = invitations.set(id, Revoked),
    ended' = recordEnd(id, Revoked),
  }

  action step = {
    nondet id = IDS.oneOf()
    nondet m = MEMBERS.oneOf()
    any { create(id), accept(id, m), revoke(id) }
  }

  // ライフサイクル: accepted と revoked は終端
  invariant terminalStaysTerminal =
    ended.keys().forall(id => invitations.get(id) == ended.get(id))

  // 各状態に到達する
  observation someAccepted = invitations.keys().exists(id => match invitations.get(id) { | Accepted(_) => true | _ => false })
  observation someRevoked = invitations.keys().exists(id => invitations.get(id) == Revoked)

  // spec/testcases/invitation/ の例: pending の招待を受諾すると accepted になる
  run acceptPendingTest =
    init.then(create("i1")).then(accept("i1", "m1"))
      .expect(invitations.get("i1") == Accepted("m1"))

  // spec/testcases/invitation/ の例: pending の招待を取り消すと revoked になる
  run revokePendingTest =
    init.then(create("i1")).then(revoke("i1"))
      .expect(invitations.get("i1") == Revoked)

  // spec/testcases/invitation/ の例: 取り消した招待は受諾できない
  run revokedCannotBeAcceptedTest =
    init.then(create("i1")).then(revoke("i1")).then(accept("i1", "m1")).fail()
}

module small {
  import invitation(IDS = Set("i1", "i2"), MEMBERS = Set("m1", "m2")).*
}
```

```bash
quint test --main invitation spec/formal/invitation.qnt
quint verify --backend tlc --main small --invariant terminalStaysTerminal spec/formal/invitation.qnt
quint verify --backend tlc --main small --no-invariant --search-observations spec/formal/invitation.qnt
```

## 例: ユースケースの並行実行

`spec/formal/createInvitation.qnt`。CreateInvitation を、同じワークスペースと Email に向けて 2 つ並行に実行する。`spec/domains/invitation.md` の INV-1 を、ポートが一意性を担保するかどうかの 2 つの解釈で検査する。

```quint
// spec/usecases/invitation.md CreateInvitation
module createInvitation {
  type Proc = str
  type Pc = Start | Checked | Done | Rejected | Conflict

  // 並行に走る CreateInvitation の実行。すべて同じワークスペースと Email に向ける
  const PROCS: Set[Proc]
  // InvitationRepository.save が INV-1 を担保するか（spec/domains/invitation.md ポート）
  const PORT_ENFORCES_UNIQUENESS: bool

  // 保存済みの pending な招待（作った実行で表す）
  var store: Set[Proc]
  var pc: Proc -> Pc

  action init = all {
    store' = Set(),
    pc' = PROCS.mapBy(_ => Start),
  }

  // findPendingByEmail を呼び、無ければ保存に進む
  action check(p) = all {
    pc.get(p) == Start,
    pc' = pc.set(p, if (store == Set()) Checked else Rejected),
    store' = store,
  }

  // save を呼ぶ
  action save(p) = all {
    pc.get(p) == Checked,
    if (PORT_ENFORCES_UNIQUENESS and store != Set())
      all { pc' = pc.set(p, Conflict), store' = store }
    else
      all { pc' = pc.set(p, Done), store' = store.union(Set(p)) },
  }

  def finished(p) = match pc.get(p) { | Done => true | Rejected => true | Conflict => true | _ => false }

  action terminating = all {
    PROCS.forall(p => finished(p)),
    store' = store,
    pc' = pc,
  }

  // どれかの実行を 1 つ進める
  action progress = {
    nondet p = PROCS.oneOf()
    any { check(p), save(p) }
  }

  action step = any { progress, terminating }

  // INV-1
  invariant atMostOnePending = store.size() <= 1

  // デッドロックしない: 全実行が終わるまで、どれかの実行を進められる
  invariant noDeadlock = PROCS.forall(p => finished(p)) or enabled(progress)

  // 保存と衝突の分岐に到達する
  observation someoneSaved = PROCS.exists(p => pc.get(p) == Done)
  observation someoneConflicted = PROCS.exists(p => pc.get(p) == Conflict)

  // 実行ごとの弱公平性を仮定すると、どの実行もいつか終わる
  temporal fairness = PROCS.forall(p => weakFair(any { check(p), save(p) }, (store, pc)))
  temporal allFinish = fairness implies eventually(PROCS.forall(p => finished(p)))
}

module unchecked {
  import createInvitation(PROCS = Set("p1", "p2"), PORT_ENFORCES_UNIQUENESS = false).*
}

module enforced {
  import createInvitation(PROCS = Set("p1", "p2"), PORT_ENFORCES_UNIQUENESS = true).*
}
```

```bash
quint verify --backend tlc --main unchecked --invariant atMostOnePending spec/formal/createInvitation.qnt
quint verify --backend tlc --main enforced --invariant atMostOnePending spec/formal/createInvitation.qnt
quint verify --backend tlc --main enforced --invariant noDeadlock spec/formal/createInvitation.qnt
quint verify --backend tlc --main enforced --no-invariant --temporal allFinish spec/formal/createInvitation.qnt
quint verify --backend tlc --main enforced --no-invariant --search-observations spec/formal/createInvitation.qnt
```

`unchecked` では、TLC が 2 つの `check` の後に 2 つの `save` が続く列で `atMostOnePending` を破る。`findings.md` の書き方は次のとおり。

- 何が起きるか: CreateInvitation を 2 つ並行に実行すると、両方の findPendingByEmail が招待なしを返し、両方の save が成功する。pending な招待が 2 つになる
- 条件: 4。INV-1 と、InvitationRepository.save の一意性の契約が食い違う
- 原因の定義元: InvitationRepository.save の一意性の契約

CreateInvitation が検索と保存を UnitOfWork で囲んでいても、spec が分離を定めていなければ、`check` と `save` は 2 つの `action` のままで、この反例は消えない。

`enforced` では、3 つの性質のどれにも反例が出ない。`check` から `Rejected` に進む分岐を消した変異（`store` が空のときだけ `check` できる）では、一方の実行が `check` と `save` を終えた後、もう一方がどの `action` も行えず、`noDeadlock` と `allFinish` の両方に違反が出る。

`unchecked` では衝突の分岐が起きないので、`someoneConflicted` に到達しない。解釈によって起きない分岐の `observation` は、その解釈のインスタンスの結果に数えない。
