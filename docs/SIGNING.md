# 签名与分发

HarmonyOS 安装 HAP 必须验签，**没有“无签名直接装”这条路**。

## 调试签名（作者本机）

DevEco 自动生成的调试证书/profile 会把设备 UDID 写进 profile：

```json
"debug-info": {
  "device-ids": ["<作者手机 UDID>"],
  "device-id-type": "udid"
}
```

这种 HAP **只能装到 profile 里列出的设备**。别人手机上会报签名/设备不匹配。

## 其他人怎么装

### 方案 A：DevEco 自动签名（推荐）

1. 用 DevEco Studio 打开 `harmony/Demo`；
2. 登录华为开发者账号；
3. 手机开启开发者模式 + USB 调试，连接电脑；
4. `File → Project Structure → Signing Configs`，勾选
   `Automatically generate signature`；
5. 重新 `Build → Build Hap(s)`，装到自己手机。

自动签名会把**你的**设备 UDID 注册进去，所以只对你有效。

### 方案 B：AGC 发布证书

> 实测：发布证书签出的 HAP 直接 `hdc install` 会报
> `9568322 signature verification failed due to not trusted app source`。
> HarmonyOS 只信任 AppGallery 分发的发布包，发布签名不能像调试签名那样侧载。
> 发布证书请配合 **AppGallery 内部测试/上架** 使用，不要指望 `hdc install`。

1. 在 [AppGallery Connect](https://developer.huawei.com/consumer/cn/) 创建应用，
   bundleName 与 `AppScope/app.json5` 一致（当前 `com.singuedene.singbox`）；
2. 生成发布证书 `.cer`、profile `.p7b`、keystore `.p12`；
3. 用 DevEco 配置签名，或 `hap-sign-tool` 手动签：

```powershell
java -jar hap-sign-tool.jar sign-app -mode localSign `
  -keyAlias <alias> -keyPwd <pwd> `
  -appCertFile <release.cer> -profileFile <release.p7b> -profileSigned 1 `
  -inFile entry-default-unsigned.hap -signAlg SHA256withECDSA `
  -keystoreFile <release.p12> -keystorePwd <pwd> `
  -outFile entry-default-signed.hap -compatibleVersion 26
```

发布证书的 profile 不绑定 UDID，但**只能通过 AppGallery 分发**；直接 `hdc install` 会被系统拒绝。
需要华为开发者账号，且应用要走 AGC 的内测/上架流程。

### 方案 C：让对方自己构建

把源码和 `libsbbridge.a`（Release 附件）给对方，让对方用 DevEco 自动签名。
适合群里有 HarmonyOS 开发环境的人。

## 安装

```powershell
hdc install -r entry-default-signed.hap
hdc shell aa start -a EntryAbility -b com.singuedene.singbox
```

首次启动会弹「是否允许使用 VPN？」，必须点允许。取消后不会卡住，可以再次点启动重试。

### 方案 D：把群员 UDID 加进调试 profile（最多 100 台）

如果只是想发给群里几个人，又不想每人装 DevEco：

1. 让对方在开发者模式下执行，拿到 UDID：

   ```powershell
   hdc shell bm get --udid
   ```

2. 在 AGC 的调试 profile 里加入这些 UDID（调试设备上限通常 100 台）；
3. 用新 profile 重新签名 HAP；
4. 对方 `hdc install -r` 安装。

注意调试 profile 有有效期（一般一年），到期要重新签。

## 仓库安全

- 不要把 `.p12`、`.p7b`、`.cer`、`build-profile.json5` 里的密码提交到 Git；
- 本仓库的 `build-profile.json5` 已清空 `signingConfigs`，签名由使用者自己配置。
