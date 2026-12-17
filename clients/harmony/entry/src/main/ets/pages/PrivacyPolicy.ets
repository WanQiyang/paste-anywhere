import { webview } from '@kit.ArkWeb';

@Entry
@Component
struct PrivacyPolicy {
  private controller: webview.WebviewController = new webview.WebviewController();

  build() {
    Column() {
      Row() {
        Button('返回').height(44).fontSize(14).fontColor('#245CDB').backgroundColor(Color.Transparent)
          .onClick(() => { this.getUIContext().getRouter().back(); })
      }.width('100%').padding({ left: 8 })

      Web({ src: $rawfile('privacy-policy/index.html'), controller: this.controller })
        .width('100%').layoutWeight(1)
        .javaScriptAccess(false).domStorageAccess(false).fileAccess(false).blockNetwork(true)
    }.width('100%').height('100%').backgroundColor('#F4F6FA')
      .padding({ bottom: $r('app.float.navigation_clearance') })
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
