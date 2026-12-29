import fs from 'node:fs';
import path from 'node:path';
import { Plugin } from 'release-it';

const PUBSPEC = path.resolve(process.cwd(), 'pubspec.yaml');

function readPubspecVersion() {
  const content = fs.readFileSync(PUBSPEC, 'utf8');
  const match = content.match(/^version:\s*(\d+\.\d+\.\d+)(?:\+(\d+))?/m);
  if (!match) throw new Error('Ligne "version:" introuvable dans pubspec.yaml');
  return { semver: match[1], build: match[2] ? Number(match[2]) : 0 };
}

export default class PubspecVersionPlugin extends Plugin {
  getName() {
    return 'dramio';
  }

  init() {
    const { semver, build } = readPubspecVersion();
    this.setContext({ latestVersion: semver, buildNumber: build });
  }

  getLatestVersion() {
    return this.getContext('latestVersion');
  }

  getIncrementedVersion({ latestVersion, increment }) {
    if (/^\d+\.\d+\.\d+$/.test(increment)) return increment;
    const [major, minor, patch] = latestVersion.split('.').map(Number);
    if (increment === 'major') return `${major + 1}.0.0`;
    if (increment === 'minor') return `${major}.${minor + 1}.0`;
    if (increment === 'patch') return `${major}.${minor}.${patch + 1}`;
    return undefined;
  }

  bump(version) {
    const nextBuild = Number(this.getContext('buildNumber')) + 1;
    const content = fs.readFileSync(PUBSPEC, 'utf8');
    const updated = content.replace(/^(version:\s*)(\d+\.\d+\.\d+)(?:\+\d+)?/m, `$1${version}+${nextBuild}`);
    if (!this.config.isDryRun) {
      fs.writeFileSync(PUBSPEC, updated, 'utf8');
    } else {
      this.log.info(`(dry-run) pubspec.yaml -> version: ${version}+${nextBuild}`);
    }
    this.setContext({ version });
  }
}
