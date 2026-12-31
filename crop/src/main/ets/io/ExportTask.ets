import { taskpool } from '@kit.ArkTS';
import { ExportJob, CropResult } from '../core/CropModel';
import { writeCrop } from './CropFiles';

@Concurrent
async function exportInWorker(snapshot: string): Promise<CropResult> {
  // Keep the TaskPool worker alive until ImageKit finishes writing the file.
  return await writeCrop(JSON.parse(snapshot) as ExportJob);
}

export async function runExport(job: ExportJob): Promise<CropResult> {
  // Never pass ArkUI observable proxies, context or a live PixelMap to a worker.
  try {
    return await taskpool.execute(new taskpool.Task(exportInWorker, JSON.stringify(job))) as CropResult;
  } catch (err) {
    throw new Error((err as Error).message || '图片处理任务未完成');
  }
}
