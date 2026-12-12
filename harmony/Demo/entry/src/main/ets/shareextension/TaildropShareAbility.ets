import { ShareExtensionAbility, Want, UIExtensionContentSession } from '@kit.AbilityKit';
import { systemShare } from '@kit.ShareKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { getActiveKernel, kernelDir } from '../common/KernelConfig';

export default class TaildropShareAbility extends ShareExtensionAbility {
  async onSessionCreate(want: Want, session: UIExtensionContentSession): Promise<void> {
    const storage: LocalStorage = new LocalStorage();
    storage.setOrCreate('taildropDirectory', kernelDir(this.context.filesDir, getActiveKernel(this.context.filesDir)));
    const uris: string[] = [];
    let error: string = '';
    try {
      const data: systemShare.SharedData = await systemShare.getSharedData(want);
      const records: systemShare.SharedRecord[] = data.getRecords();
      for (let i = 0; i < records.length; i++) {
        const record: systemShare.SharedRecord = records[i];
        if (record.uri) { uris.push(record.uri); }
        else if (record.content) {
          const path: string = this.context.cacheDir + '/shared-' + Date.now().toString() + '-' + i.toString() + '.txt';
          const file: fs.File = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
          try { fs.writeSync(file.fd, record.content); } finally { fs.closeSync(file); }
          uris.push(path);
        }
      }
    } catch (e) { error = (e as Error).message; }
    storage.setOrCreate('taildropSharedURIs', uris);
    storage.setOrCreate('taildropShareError', error);
    session.loadContent('pages/TaildropShare', storage);
  }
}
