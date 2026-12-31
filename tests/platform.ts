// Compiled alongside the real ArkCrop models by check.sh in its temp directory.
import { CropResult, ExportJob, SourceInfo } from './CropModel';

export const images = new Map<string, string>();
export const files = new Map<string, string>();
export const jobs: ExportJob[] = [];

export const fileIo = {
  access: async (key: string) => files.has(key),
  unlink: async (key: string) => files.delete(key)
};
export const fileUri = {
  FileUri: class {
    path: string;
    constructor(uri: string) { this.path = uri.replace(/^file:\/\/[^/]+/, ''); }
  },
  getUriFromPath: (path: string) => 'file://local' + path
};

export const hash = {
  async hash(path: string, algorithm: string): Promise<string> {
    if (!images.has(path) || algorithm !== 'sha256') {
      throw new Error('No fingerprint available');
    }
    return images.get(path) as string;
  }
};

export interface Preview {
  source: SourceInfo;
  pixels: { release(): Promise<void> };
}
export async function readSourceInfo(uri: string): Promise<SourceInfo> {
  if (!images.has(uri)) {
    throw new Error('Missing input');
  }
  return { width: 1800, height: 1200, orientation: 1 };
}
export async function loadPreview(uri: string): Promise<Preview> {
  return { source: await readSourceInfo(uri), pixels: { release: async () => {} } };
}
export async function runExport(job: ExportJob): Promise<CropResult> {
  jobs.push(job);
  const input = job.options.sourceUri;
  const output = job.directory + '/result-' + jobs.length;
  files.set(output, images.get(input) as string);
  return { sourceUri: input, outputPath: output, outputUri: output, crop: job.frame,
    width: job.frame.width, height: job.frame.height, format: job.options.format, sizeBytes: 1, circular: false };
}
