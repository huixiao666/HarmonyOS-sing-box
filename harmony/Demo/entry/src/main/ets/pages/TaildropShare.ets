import { TailscaleTools } from '../components/TailscaleTools';

@Entry({ useSharedStorage: true })
@Component
struct TaildropShare {
  @LocalStorageProp('taildropDirectory') directory: string = '';
  @LocalStorageProp('taildropSharedURIs') uris: string[] = [];
  @LocalStorageProp('taildropShareError') error: string = '';
  build() {
    Column({ space: 16 }) {
      Text('Taildrop').fontSize(24).fontColor($r('app.color.text'))
      if (this.error) { Text(this.error).fontColor('#df4545') }
      else if (this.uris.length === 0) { Text('没有可发送的文件').fontColor($r('app.color.text_dim')) }
      else {
        Text('选择已运行的 Tailscale 端点和接收设备。').fontColor($r('app.color.text_dim'))
        TailscaleTools({ directory: this.directory, running: true, shareURIs: this.uris })
      }
    }.width('100%').height('100%').padding(20).backgroundColor($r('app.color.bg'))
  }
}
