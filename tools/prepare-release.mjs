// Run from any directory. No publish, tag, push or credential access.
import { execFileSync } from 'node:child_process';
import { copyFileSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { strict as assert } from 'node:assert';

process.chdir(fileURLToPath(new URL('../', import.meta.url)));
const read = name => readFileSync(name, 'utf8');
const run = (name, ...args) => execFileSync(name, args, { stdio: 'inherit' });
const pkg = JSON.parse(read('crop/oh-package.json5'));
const { version } = pkg;
assert.equal(pkg.name, '@ark/crop');
assert.match(version, /^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$/);
const artifact = 'ark-crop-' + version + '.har';
const moduleDoc = read('crop/README.md');
const demo = [
  '<p align="center">',
  '  <img src="ArkCrop.gif" alt="ArkCrop 自由裁剪、双击放大、多图切换和头像导出示意" width="300" />',
  '</p>', '', '## 目录'
].join('\n');
const repoDoc = moduleDoc
  .replace('## 目录', demo)
  .replace('https://raw.githubusercontent.com/kumaleap/ArkCrop/v' + version + '/example.png', 'example.png')
  .replace('](oh-package.json5)', '](crop/oh-package.json5)')
  .replace('](example/README.md)', '](crop/example/README.md)')
  .replace('- [更新日志](CHANGELOG.md)', [
    '- [真机 Demo 与测试](docs/DEVELOPMENT.md)',
    '- [发布到 OpenHarmony 中心仓](docs/PUBLISH.md)',
    '- [更新日志](crop/CHANGELOG.md)'
  ].join('\n'));
if (process.argv.length === 3 && process.argv[2] === '--sync-readme') {
  writeFileSync('README.md', repoDoc);
  console.log('已根据 crop/README.md 更新仓库首页');
  process.exit(0);
}
assert.equal(process.argv.length, 2, '仅支持无参数打包或 --sync-readme');
assert.ok(read('README.md') === repoDoc, '请运行 node tools/prepare-release.mjs --sync-readme');
assert.ok(moduleDoc.includes('version-' + version + '-green.svg') && moduleDoc.includes('install ./' + artifact),
  '请同步 README 版本徽章和本地安装命令');
assert.ok(repoDoc.includes('](example.png)') && moduleDoc.includes('/releases/tag/v' + version + ')'),
  '请同步示例图片和 GitHub Release 链接的版本');
assert.ok(read('crop/CHANGELOG.md').includes('## [' + version + ']'), '更新日志缺少当前版本');
assert.equal(read('LICENSE'), read('crop/LICENSE'));
assert.ok(readFileSync('ArkCrop.gif').subarray(0, 3).toString() === 'GIF');
for (const link of repoDoc.matchAll(/\]\(([^)#]+)\)/g)) {
  if (!link[1].includes('://')) readFileSync(link[1]);
}
run('sh', 'tests/check.sh');
run('hvigorw', '--mode', 'module', '-p', 'product=default', '-p', 'module=crop@default',
  '-p', 'buildMode=release', 'assembleHar', '--no-daemon');
const har = 'crop/build/default/outputs/default/crop.har';
const extract = path => execFileSync('tar', ['-xOf', har, 'package/' + path], { encoding: 'utf8' });
const meta = JSON.parse(extract('oh-package.json5'));
for (const key of ['name', 'version', 'main', 'license', 'repository', 'author', 'homepage', 'bugs',
  'keywords', 'description', 'engines', 'compatibleSdkVersion', 'compileSdkVersion', 'dependencies']) {
  assert.deepEqual(meta[key], pkg[key], 'HAR 元数据与源码不符 ' + key);
}
assert.equal(meta.metadata.debug, false, '需要 release 模式 HAR');
for (const name of ['README.md', 'LICENSE', 'CHANGELOG.md', 'example/README.md', pkg.main]) {
  assert.ok(extract(name) === read('crop/' + name), 'HAR 缺失或未同步 ' + name);
}
const paths = execFileSync('tar', ['-tf', har], { encoding: 'utf8' }).trim().split('\n');
assert.ok(paths.every(p => p.startsWith('package/') &&
  !/(^|\/)(entry|\.git|\.ohpmrc|local\.properties)(\/|$)|\.(p12|p7b|cer|jks|key)$/i.test(p)),
  'HAR 包含意外文件，请检查归档内容');
run('ohpm', 'prepublish', har);
mkdirSync('build/release', { recursive: true });
const path = 'build/release/' + artifact;
copyFileSync(har, path);
console.log('已通过 OHPM 本地校验，未上传。发布文件 ' + path);
