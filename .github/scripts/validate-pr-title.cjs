//
// プルリクエストのタイトルが Conventional Commits に準拠しているか検証する。
//
// このリポジトリはスカッシュマージの設定により、プルリクエストのタイトルが
// そのまま main のコミット件名になる。ここで弾いたタイトルは main の履歴に入らない。
//
// CI からは actions/github-script 経由で `run` が呼ばれる。
// 手元で確認する場合は次のように実行する。
//
//   node .github/scripts/validate-pr-title.cjs "fix(chat): 不具合を修正する"
//

'use strict';

const TYPES = [
  'build',
  'chore',
  'ci',
  'docs',
  'feat',
  'fix',
  'perf',
  'refactor',
  'revert',
  'style',
  'test',
];

// スコープは小文字英数字で始まり、`remote-config` のようにハイフンを含められる。
// `feat(client,pages):` のようにカンマ区切りで複数指定することもできる。
const SCOPE_NAME = '[a-z0-9][a-z0-9._/-]*';
const SCOPE = `${SCOPE_NAME}(?:,${SCOPE_NAME})*`;

// 破壊的変更を表す `!` は、スコープの有無にかかわらずコロンの直前に置ける。
const TITLE_PATTERN = new RegExp(
  `^(?:${TYPES.join('|')})(?:\\((?:${SCOPE})\\))?!?: (?<subject>.+)$`,
  'u',
);

// 違反の原因を特定できなかった場合に使う、形式そのものの説明。
const MALFORMED_HEADER_REASON =
  '`<Type>(<Scope>): <件名>` の形式になっていません。Type の直後にコロンと半角スペースが必要です。';

/**
 * 違反しているタイトルについて、何がどう悪いのかを具体的に指摘する。
 * 実際に main の履歴へ混入した誤りを優先して診断する。
 *
 * @param {string} title
 * @returns {string}
 */
function diagnose(title) {
  if (/^\[#?\d+\]/u.test(title)) {
    return [
      '先頭に Issue 番号のプレフィックスが付いています。',
      'Conventional Commits では先頭が Type でなければなりません。',
      'Issue 番号は本文の Related Issue に記載してください。',
    ].join('\n');
  }

  if (/^doc[(!:]/u.test(title)) {
    return 'Type が `doc` になっています。正しくは `docs` です。';
  }

  const header = /^(?<type>[A-Za-z]+)(?:\((?<scope>[^)]*)\))?!?:/u.exec(title);
  if (header === null) {
    return MALFORMED_HEADER_REASON;
  }

  const { type, scope } = header.groups;

  if (!TYPES.includes(type)) {
    if (TYPES.includes(type.toLowerCase())) {
      return `Type \`${type}\` に大文字が含まれています。Type はすべて小文字で記載してください。`;
    }
    return `Type \`${type}\` は使用できません。`;
  }

  if (scope !== undefined && !new RegExp(`^${SCOPE}$`, 'u').test(scope)) {
    return (
      `スコープ \`${scope}\` の形式が誤っています。` +
      'それぞれ小文字の英数字で始め、以降は小文字の英数字と `-` `_` `.` `/` が使えます。' +
      '複数指定するときは `feat(client,pages):` のようにカンマで区切ります。'
    );
  }

  const rest = title.slice(header[0].length);
  if (rest === '') {
    return '件名がありません。コロンの後に半角スペースと件名を続けてください。';
  }
  if (!rest.startsWith(' ')) {
    return 'コロンの後に半角スペースがありません。';
  }

  return MALFORMED_HEADER_REASON;
}

/**
 * @param {string} title
 * @returns {{ valid: true } | { valid: false, reason: string }}
 */
function validatePullRequestTitle(title) {
  if (typeof title !== 'string' || title === '') {
    return { valid: false, reason: 'タイトルが空です。' };
  }

  if (title !== title.trim()) {
    return { valid: false, reason: 'タイトルの前後に空白が含まれています。' };
  }

  const match = TITLE_PATTERN.exec(title);
  if (match === null) {
    return { valid: false, reason: diagnose(title) };
  }

  const { subject } = match.groups;

  if (subject.trim() === '') {
    return { valid: false, reason: '件名が空白のみです。' };
  }

  // Conventional Commits の慣習として、件名は句点で終わらせない。
  if (subject.endsWith('.') || subject.endsWith('。')) {
    return {
      valid: false,
      reason: '件名が句点で終わっています。末尾の `.` または `。` を削除してください。',
    };
  }

  return { valid: true };
}

/**
 * ジョブのサマリーにそのまま貼れる Markdown の報告を組み立てる。
 *
 * @param {string} title
 * @param {{ valid: boolean, reason?: string }} result
 * @returns {string}
 */
function buildReport(title, result) {
  if (result.valid) {
    return [
      '### ✅ プルリクエストのタイトルは Conventional Commits に準拠しています',
      '',
      `\`${title}\``,
      '',
    ].join('\n');
  }

  return [
    '### ❌ プルリクエストのタイトルが Conventional Commits に準拠していません',
    '',
    '受け取ったタイトル:',
    '',
    '```text',
    title,
    '```',
    '',
    result.reason,
    '',
    '#### 期待する形式',
    '',
    '```text',
    '<Type>(<Scope>): <件名>',
    '```',
    '',
    '- Scope は省略できます。破壊的変更は `feat(client)!: ...` のように `!` を付けます',
    `- 使用できる Type: ${TYPES.map((type) => `\`${type}\``).join(', ')}`,
    '',
    '#### 例',
    '',
    '```text',
    'fix(chat): 回答が空のときに空の吹き出しが表示される問題を修正する',
    'feat(client): 年末年始イベント「年越しの留守番」を追加する',
    'docs: Git とレビューの進め方を追加する',
    '```',
    '',
  ].join('\n');
}

/**
 * actions/github-script から呼ばれる入口。
 *
 * タイトルはワークフローの式ではなく API から読み取る。誰でも編集できる外部入力を
 * `run` へ展開しないことで、コマンドインジェクションの余地をなくしている。
 *
 * @param {{ core: object, context: object, github: object }} args
 * @returns {Promise<void>}
 */
async function run({ core, context, github }) {
  const number = context.payload?.pull_request?.number;

  if (typeof number !== 'number') {
    core.setFailed('イベントのペイロードにプルリクエストが含まれていません。');
    return;
  }

  // `context.payload` はイベントが発生した時点の内容で固定される。過去の実行を
  // 再実行すると古いタイトルを検証してしまい、非準拠に変更した後でも成功した
  // 実行を再実行すれば成功ステータスを上書きできてしまう。
  // それを防ぐため、現在のタイトルを API から取得する。
  const { data: pullRequest } = await github.rest.pulls.get({
    owner: context.repo.owner,
    repo: context.repo.repo,
    pull_number: number,
  });

  const title = pullRequest.title;

  if (typeof title !== 'string') {
    core.setFailed('プルリクエストのタイトルを取得できませんでした。');
    return;
  }

  const result = validatePullRequestTitle(title);
  const report = buildReport(title, result);

  // ログを開かなくても理由が分かるよう、ジョブのサマリーに残す。
  await core.summary.addRaw(report, true).write();

  if (!result.valid) {
    // 注釈は 1 行で表示されるため、理由の 1 行目だけを渡す。
    core.setFailed(
      `プルリクエストのタイトルが Conventional Commits に準拠していません。${result.reason.split('\n')[0]}`,
    );
    return;
  }

  core.info(report);
}

module.exports = { TYPES, validatePullRequestTitle, buildReport, run };

// 手元から直接実行された場合は、引数のタイトルを検証する。
if (require.main === module) {
  const title = process.argv[2];
  const result = validatePullRequestTitle(title);
  process.stdout.write(`${buildReport(title ?? '', result)}\n`);
  process.exitCode = result.valid ? 0 : 1;
}
