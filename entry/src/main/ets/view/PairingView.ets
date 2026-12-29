import { scanBarcode, scanCore } from '@kit.ScanKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppRuntime } from '../common/AppRuntime';
import { RES } from '../common/Res';
import { Log } from '../common/Logger';
import { ConnState } from '../core/cmux/CmuxConnection';
import { PairingInfo, parsePairingText } from '../core/pairing/PairingLink';
import { AppStore } from '../store/AppStore';

/** Scan Kit reports this code when the user backs out of the scan page. */
const SCAN_CANCELLED: number = scanCore.ScanErrorCode.SCAN_SERVICE_CANCELED;
const DEFAULT_PORT: string = '9477';

/**
 * Shown until a Mac is paired. Pairs by scanning the gateway's QR code or by
 * typing the host, port and token it prints.
 */
@ComponentV2
export struct PairingView {
  private store: AppStore = AppStore.instance;
  @Local host: string = '';
  @Local port: string = DEFAULT_PORT;
  @Local token: string = '';
  @Local saving: boolean = false;
  /** Chosen here for typed pairings; a scanned link may ask for it with ro=1. */
  @Local readOnly: boolean = false;

  private async scan(): Promise<void> {
    try {
      const options: scanBarcode.ScanOptions = {
        scanTypes: [scanCore.ScanType.QR_CODE],
        enableMultiMode: false,
        enableAlbum: true
      };
      const result: scanBarcode.ScanResult =
        await scanBarcode.startScanForResult(AppRuntime.context(), options);
      const info = parsePairingText(result.originalValue);
      if (info === null) {
        this.store.showToast(RES.string('pairing_invalid'));
        return;
      }
      info.readOnly = info.readOnly || this.readOnly;
      await this.apply(info);
    } catch (e) {
      const err = e as BusinessError;
      if (err.code !== SCAN_CANCELLED) {
        Log.warn('scan failed: ' + err.code.toString() + ' ' + err.message);
        this.store.showToast(RES.string('pairing_scan_failed'));
      }
    }
  }

  private applyManual(): void {
    const info: PairingInfo = {
      host: this.host.trim(),
      port: Math.floor(Number(this.port)),
      token: this.token.trim(),
      name: '',
      readOnly: this.readOnly
    };
    if (info.host === '' || !(info.port > 0) || info.token.length < 16) {
      this.store.showToast(RES.string('pairing_invalid'));
      return;
    }
    this.apply(info);
  }

  private async apply(info: PairingInfo): Promise<void> {
    this.saving = true;
    try {
      await this.store.applyPairing(AppRuntime.context(), info);
    } finally {
      this.saving = false;
    }
  }

  build() {
    Scroll() {
      Column({ space: 16 }) {
        Text($r('app.string.pairing_title'))
          .fontSize(26)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
        Text($r('app.string.pairing_intro'))
          .fontSize(14)
          .fontColor($r('app.color.text_secondary'))
        Button($r('app.string.pairing_scan'))
          .width('100%')
          .height(44)
          .enabled(!this.saving)
          .onClick(() => {
            this.scan();
          })
        Text($r('app.string.pairing_or'))
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
        TextInput({ placeholder: $r('app.string.pairing_host_hint'), text: this.host!! })
          .type(InputType.Normal)
          .height(42)
          .backgroundColor($r('app.color.surface'))
          .fontColor($r('app.color.text_primary'))
        TextInput({ placeholder: DEFAULT_PORT, text: this.port!! })
          .type(InputType.Number)
          .height(42)
          .backgroundColor($r('app.color.surface'))
          .fontColor($r('app.color.text_primary'))
        TextInput({ placeholder: $r('app.string.pairing_token'), text: this.token!! })
          .type(InputType.Normal)
          .height(42)
          .backgroundColor($r('app.color.surface'))
          .fontColor($r('app.color.text_primary'))
        Row({ space: 12 }) {
          Column({ space: 2 }) {
            Text($r('app.string.pairing_read_only'))
              .fontSize(14)
              .fontColor($r('app.color.text_primary'))
            Text($r('app.string.pairing_read_only_hint'))
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          Toggle({ type: ToggleType.Switch, isOn: this.readOnly })
            .selectedColor($r('app.color.accent'))
            .onChange((on: boolean) => {
              this.readOnly = on;
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        Button($r('app.string.pairing_connect'))
          .width('100%')
          .height(44)
          .enabled(!this.saving)
          .onClick(() => {
            this.applyManual();
          })
        if (this.store.connState === ConnState.Connecting) {
          Row({ space: 8 }) {
            LoadingProgress().width(20).height(20)
            Text($r('app.string.state_connecting')).fontColor($r('app.color.text_secondary'))
          }
        }
      }
      .width('100%')
      .padding(24)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.background'))
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
  }
}
