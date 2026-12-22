//
// validate-pr-title.cjs のテスト。
//
// 使い方:
//   node --test ".github/scripts/*.test.cjs"
//

'use strict';

const assert = require('node:assert/strict');
const test = require('node:test');

const { validatePullRequestTitle, run } = require('./validate-pr-title.cjs');

/** 準拠しているとみなすべきタイトル */
const ACCEPTED = [
  'feat: 新機能を追加する',
  'fix(chat): 回答が空のときに空の吹き出しが表示される問題を修正する',
  'docs: Git とレビューの進め方を追加する',
  'revert: 直前の変更を取り消す',
  'chore(deps): update dependency java-jdk to v17.0.20+101',
  'build(client): Flutter を 3.44.9 に更新する',
  'feat(remote-config): プレクトラム結社の知識を答えられるようにする',
  'feat(client,pages): 複数のスコープを指定する',
  // スコープの診断メッセージが案内している文字は、実際に通ること。
  // 片方だけ変えるとメッセージが嘘になるため、ここで固定しておく。
  'fix(remote-config): ハイフンを含むスコープ',
  'fix(a_b): アンダースコアを含むスコープ',
  'fix(a/b): スラッシュを含むスコープ',
  'fix(a.b): ピリオドを含むスコープ',
  'feat!: スコープのない破壊的変更',
  'feat(client)!: スコープのある破壊的変更',
  // 件名に記号やコロンを含んでも構わない。
  'fix(chat): 返答のJSONが壊れたときに素のJSONが表示される問題を修正',
  'ci: `edited` と `synchronize` の両方で実行する',
];

/**
 * 日本語の件名が、句点の判定に巻き込まれて誤って弾かれないこと。
 *
 * シェルの正規表現では文字クラスがバイト単位で評価されるため、
 * 「む」(U+3080) の末尾バイトが「。」(U+3002) の構成バイトと一致して
 * 誤検知する。同じ誤りを再発させないために残している。
 */
const ACCEPTED_ENDING_WITH_MULTIBYTE = [
  'feat(client): 破壊的変更を含む',
  'fix(chat): 送信したメッセージがモデルに二重に渡される問題を修正',
  'feat(settings): アカウントのログイン機能を隠す',
  'feat(pages): ランディングページにストアバッジを追加',
];

/** 弾くべきタイトルと、理由に含まれていてほしい文字列 */
const REJECTED = [
  // 実際に main の履歴へ混入した誤り
  ['[#546]fix(chat): 結社マスターモードで関数の結果を返すとエラーになる問題を修正', 'Issue 番号'],
  ['doc: 機能・施策の企画ガイドラインを追加する', '`docs`'],
  // そのほかの違反
  ['', '空'],
  ['単なる日本語のタイトル', '形式'],
  ['wip: 定義されていない Type', '使用できません'],
  ['Fix(chat): Type に大文字が含まれる', '大文字'],
  ['FEAT: Type がすべて大文字', '大文字'],
  ['fix(Chat): スコープに大文字が含まれる', 'スコープ'],
  // 列挙された文字だけでも、先頭が英数字でなければ通らない。
  // 診断メッセージが先頭文字の制約を伝えていること。
  ['fix(.chat): スコープが記号で始まる', '始め'],
  ['fix(-chat): スコープがハイフンで始まる', '始め'],
  ['fix(chat):コロンの後に半角スペースがない', '半角スペース'],
  ['fix(chat):', '件名'],
  // 前後の空白の検査が先に当たるため、診断は件名ではなく空白について返る。
  ['fix(chat): ', '空白'],
  ['fix: 件名が句点で終わる。', '句点'],
  ['fix: subject ends with a full stop.', '句点'],
  [' fix: タイトルの前後に空白がある ', '空白'],
];

/** actions/github-script が渡す `core` の、このスクリプトが使う部分だけの代役 */
function createCoreStub() {
  const record = { failures: [], infos: [], summary: '', summaryWritten: false };

  const summary = {
    addRaw(text) {
      record.summary += text;
      return summary;
    },
    async write() {
      record.summaryWritten = true;
      return summary;
    },
  };

  return {
    record,
    summary,
    setFailed(message) {
      record.failures.push(message);
    },
    info(message) {
      record.infos.push(message);
    },
  };
}

test('Conventional Commits に準拠したタイトルを受け入れる', () => {
  for (const title of [...ACCEPTED, ...ACCEPTED_ENDING_WITH_MULTIBYTE]) {
    const result = validatePullRequestTitle(title);
    assert.equal(
      result.valid,
      true,
      `受け入れられるべきタイトルが弾かれた: ${title} (${result.reason})`,
    );
  }
});

test('準拠していないタイトルを、理由とともに弾く', () => {
  for (const [title, expectedInReason] of REJECTED) {
    const result = validatePullRequestTitle(title);
    assert.equal(result.valid, false, `弾かれるべきタイトルが通った: ${title}`);
    assert.ok(
      result.reason.includes(expectedInReason),
      `理由に "${expectedInReason}" が含まれていない: ${title} (${result.reason})`,
    );
  }
});

test('文字列以外を渡しても例外を投げない', () => {
  for (const title of [undefined, null, 0, {}, []]) {
    assert.equal(validatePullRequestTitle(title).valid, false);
  }
});

/** actions/github-script が渡す `github` の、このスクリプトが使う部分だけの代役 */
function createGithubStub(title) {
  const record = { requests: [] };

  return {
    record,
    rest: {
      pulls: {
        async get(parameters) {
          record.requests.push(parameters);
          return { data: { title } };
        },
      },
    },
  };
}

/** `context` の代役。`payload` のタイトルは API のものと区別できるようにしておく。 */
function createContext(number, payloadTitle = 'feat: ペイロードに載っている古いタイトル') {
  return {
    repo: { owner: 'shotaIDE', repo: 'cavivara-chat' },
    payload: { pull_request: { number, title: payloadTitle } },
  };
}

test('run は準拠したタイトルで失敗させず、サマリーを書き出す', async () => {
  const core = createCoreStub();
  const github = createGithubStub('feat(client): 新機能を追加する');

  await run({ core, context: createContext(556), github });

  assert.deepEqual(core.record.failures, []);
  assert.equal(core.record.summaryWritten, true);
  assert.ok(core.record.summary.includes('✅'));
});

test('run は準拠していないタイトルで失敗させ、理由を注釈に出す', async () => {
  const core = createCoreStub();
  const github = createGithubStub('[#546]fix(chat): 問題を修正');

  await run({ core, context: createContext(556), github });

  assert.equal(core.record.failures.length, 1);
  assert.ok(core.record.failures[0].includes('Issue 番号'));
  // 注釈は 1 行で表示されるため、改行を含めない。
  assert.ok(!core.record.failures[0].includes('\n'));
  assert.equal(core.record.summaryWritten, true);
  assert.ok(core.record.summary.includes('❌'));
});

test('run はペイロードではなく API から取得したタイトルを検証する', async () => {
  // 過去の実行を再実行すると `context.payload` は古いタイトルを持つ。
  // そのタイトルで判定すると、非準拠に変更した後でも成功ステータスを
  // 上書きできてしまうため、API の内容を使う。
  const core = createCoreStub();
  const github = createGithubStub('doc: API から取得した非準拠のタイトル');
  const context = createContext(556, 'feat: ペイロードに載っている準拠したタイトル');

  await run({ core, context, github });

  assert.equal(core.record.failures.length, 1);
  assert.ok(core.record.failures[0].includes('`docs`'));
  assert.deepEqual(github.record.requests, [
    { owner: 'shotaIDE', repo: 'cavivara-chat', pull_number: 556 },
  ]);
});

test('run はペイロードにプルリクエストがなければ失敗させる', async () => {
  const core = createCoreStub();
  const github = createGithubStub('feat: 呼ばれないはずのタイトル');

  await run({ core, context: { repo: {}, payload: {} }, github });

  assert.equal(core.record.failures.length, 1);
  assert.ok(core.record.failures[0].includes('ペイロード'));
  // API を呼ぶ前に打ち切る。
  assert.deepEqual(github.record.requests, []);
});
