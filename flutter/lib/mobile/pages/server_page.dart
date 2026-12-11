import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/desktop/pages/desktop_home_page.dart';
import 'package:flutter_hbb/mobile/widgets/dialog.dart';
import 'package:flutter_hbb/models/chat_model.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';

import '../../common.dart';
import '../../common/widgets/dialog.dart';
import '../../consts.dart';
import '../../models/platform_model.dart';
import '../../models/server_model.dart';
import '../../utils/android_documents.dart';
import '../../desktop/widgets/uzak_paylas.dart';
import '../../desktop/widgets/uzak_tema.dart';
import '../widgets/uzak_paylasim_gecmisi.dart';
import 'home_page.dart';

class ServerPage extends StatefulWidget implements PageShape {
  @override
  final title = 'Paylaş';

  @override
  final icon = const Icon(Icons.wifi_tethering);

  @override
  final appBarActions = (!bind.isDisableSettings() &&
          bind.mainGetBuildinOption(key: kOptionHideSecuritySetting) != 'Y')
      ? [_DropDownAction()]
      : [];

  ServerPage({Key? key}) : super(key: key);

  @override
  State<StatefulWidget> createState() => _ServerPageState();
}

class _DropDownAction extends StatelessWidget {
  _DropDownAction();

  // should only have one action
  final actions = [
    PopupMenuButton<String>(
        tooltip: "",
        icon: const Icon(Icons.more_vert),
        itemBuilder: (context) {
          listTile(String text, bool checked) {
            return ListTile(
                title: Text(translate(text)),
                trailing: Icon(
                  Icons.check,
                  color: checked ? null : Colors.transparent,
                ));
          }

          final approveMode = gFFI.serverModel.approveMode;
          final verificationMethod = gFFI.serverModel.verificationMethod;
          final showPasswordOption = approveMode != 'click';
          final isApproveModeFixed = isOptionFixed(kOptionApproveMode);
          final isNumericOneTimePasswordFixed =
              isOptionFixed(kOptionAllowNumericOneTimePassword);
          final isAllowNumericOneTimePassword =
              gFFI.serverModel.allowNumericOneTimePassword;
          return [
            if (!isChangeIdDisabled())
              PopupMenuItem(
                enabled: gFFI.serverModel.connectStatus > 0,
                value: "changeID",
                child: Text(translate("Change ID")),
              ),
            if (!isChangeIdDisabled()) const PopupMenuDivider(),
            PopupMenuItem(
              value: 'AcceptSessionsViaPassword',
              child: listTile(
                  'Accept sessions via password', approveMode == 'password'),
              enabled: !isApproveModeFixed,
            ),
            PopupMenuItem(
              value: 'AcceptSessionsViaClick',
              child:
                  listTile('Accept sessions via click', approveMode == 'click'),
              enabled: !isApproveModeFixed,
            ),
            PopupMenuItem(
              value: "AcceptSessionsViaBoth",
              child: listTile("Accept sessions via both",
                  approveMode != 'password' && approveMode != 'click'),
              enabled: !isApproveModeFixed,
            ),
            if (showPasswordOption) const PopupMenuDivider(),
            if (showPasswordOption &&
                verificationMethod != kUseTemporaryPassword &&
                !isChangePermanentPasswordDisabled())
              PopupMenuItem(
                value: "setPermanentPassword",
                child: Text(translate("Set permanent password")),
              ),
            if (showPasswordOption &&
                verificationMethod != kUsePermanentPassword)
              PopupMenuItem(
                value: "setTemporaryPasswordLength",
                child: Text(translate("One-time password length")),
              ),
            if (showPasswordOption &&
                verificationMethod != kUsePermanentPassword)
              PopupMenuItem(
                value: "allowNumericOneTimePassword",
                child: listTile(translate("Numeric one-time password"),
                    isAllowNumericOneTimePassword),
                enabled: !isNumericOneTimePasswordFixed,
              ),
            if (showPasswordOption) const PopupMenuDivider(),
            if (showPasswordOption)
              PopupMenuItem(
                value: kUseTemporaryPassword,
                child: listTile('Use one-time password',
                    verificationMethod == kUseTemporaryPassword),
              ),
            if (showPasswordOption)
              PopupMenuItem(
                value: kUsePermanentPassword,
                child: listTile('Use permanent password',
                    verificationMethod == kUsePermanentPassword),
              ),
            if (showPasswordOption)
              PopupMenuItem(
                value: kUseBothPasswords,
                child: listTile(
                    'Use both passwords',
                    verificationMethod != kUseTemporaryPassword &&
                        verificationMethod != kUsePermanentPassword),
              ),
          ];
        },
        onSelected: (value) async {
          if (value == "changeID") {
            changeIdDialog();
          } else if (value == "setPermanentPassword") {
            setPasswordDialog();
          } else if (value == "setTemporaryPasswordLength") {
            setTemporaryPasswordLengthDialog(gFFI.dialogManager);
          } else if (value == "allowNumericOneTimePassword") {
            gFFI.serverModel.switchAllowNumericOneTimePassword();
            gFFI.serverModel.updatePasswordModel();
          } else if (value == kUsePermanentPassword ||
              value == kUseTemporaryPassword ||
              value == kUseBothPasswords) {
            callback() {
              bind.mainSetOption(key: kOptionVerificationMethod, value: value);
              gFFI.serverModel.updatePasswordModel();
            }

            if (value == kUsePermanentPassword &&
                (await bind.mainGetCommon(key: "permanent-password-set")) !=
                    "true") {
              if (isChangePermanentPasswordDisabled()) {
                callback();
                return;
              }
              setPasswordDialog(notEmptyCallback: callback);
            } else {
              callback();
            }
          } else if (value.startsWith("AcceptSessionsVia")) {
            value = value.substring("AcceptSessionsVia".length);
            if (value == "Password") {
              gFFI.serverModel.setApproveMode('password');
            } else if (value == "Click") {
              gFFI.serverModel.setApproveMode('click');
            } else {
              gFFI.serverModel.setApproveMode(defaultOptionApproveMode);
            }
          }
        })
  ];

  @override
  Widget build(BuildContext context) {
    return actions[0];
  }
}

class _ServerPageState extends State<ServerPage> {
  Timer? _updateTimer;
  // Uzak: bağlı olanların süresi ("12 dk") güncel kalsın.
  Timer? _sureTimer;

  @override
  void initState() {
    super.initState();
    _updateTimer = periodic_immediate(const Duration(seconds: 3), () async {
      await gFFI.serverModel.fetchID();
      if (UzakPaylas.durum.value.id.isEmpty) await UzakPaylas.yukle();
    });
    _sureTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
    gFFI.serverModel.checkAndroidPermission();
    UzakPaylas.yukle();
  }

  @override
  void dispose() {
    _updateTimer?.cancel();
    _sureTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    checkService();
    return ChangeNotifierProvider.value(
        value: gFFI.serverModel,
        child: Consumer<ServerModel>(
            builder: (context, serverModel, child) => SingleChildScrollView(
                  controller: gFFI.serverModel.controller,
                  child: Column(
                    children: [
                      buildPresetPasswordWarningMobile(),
                      _UzakPaylasSayfasi(serverModel),
                    ],
                  ),
                )));
  }
}

void checkService() async {
  gFFI.invokeMethod("check_service");
}

class ServiceNotRunningNotification extends StatelessWidget {
  ServiceNotRunningNotification({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final serverModel = Provider.of<ServerModel>(context);

    return PaddingCard(
        title: translate("Service is not running"),
        titleIcon:
            const Icon(Icons.warning_amber_sharp, color: Colors.redAccent),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(translate("android_start_service_tip"),
                    style:
                        const TextStyle(fontSize: 12, color: MyTheme.darkGray))
                .marginOnly(bottom: 8),
            ElevatedButton.icon(
                icon: const Icon(Icons.play_arrow),
                onPressed: () {
                  if (gFFI.userModel.userName.value.isEmpty &&
                      bind.mainGetLocalOption(key: "show-scam-warning") !=
                          "N") {
                    showScamWarning(context, serverModel);
                  } else {
                    serverModel.toggleService();
                  }
                },
                label: Text(translate("Start service")))
          ],
        ));
  }
}

class ScamWarningDialog extends StatefulWidget {
  final ServerModel serverModel;

  ScamWarningDialog({required this.serverModel});

  @override
  ScamWarningDialogState createState() => ScamWarningDialogState();
}

class ScamWarningDialogState extends State<ScamWarningDialog> {
  int _countdown = bind.isCustomClient() ? 0 : 12;
  bool show_warning = false;
  late Timer _timer;
  late ServerModel _serverModel;

  @override
  void initState() {
    super.initState();
    _serverModel = widget.serverModel;
    startCountdown();
  }

  void startCountdown() {
    const oneSecond = Duration(seconds: 1);
    _timer = Timer.periodic(oneSecond, (timer) {
      setState(() {
        _countdown--;
        if (_countdown <= 0) {
          timer.cancel();
        }
      });
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isButtonLocked = _countdown > 0;

    return AlertDialog(
      content: ClipRRect(
        borderRadius: BorderRadius.circular(20.0),
        child: SingleChildScrollView(
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topRight,
                end: Alignment.bottomLeft,
                colors: [
                  Color(0xffe242bc),
                  Color(0xfff4727c),
                ],
              ),
            ),
            padding: EdgeInsets.all(25.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.warning_amber_sharp,
                      color: Colors.white,
                    ),
                    SizedBox(width: 10),
                    Text(
                      translate("Warning"),
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 20.0,
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 20),
                Center(
                  child: Image.asset(
                    'assets/scam.png',
                    width: 180,
                  ),
                ),
                SizedBox(height: 18),
                Text(
                  translate("scam_title"),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 22.0,
                  ),
                ),
                SizedBox(height: 18),
                Text(
                  "${translate("scam_text1")}\n\n${translate("scam_text2")}\n",
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 16.0,
                  ),
                ),
                Row(
                  children: <Widget>[
                    Checkbox(
                      value: show_warning,
                      onChanged: (value) {
                        setState(() {
                          show_warning = value!;
                        });
                      },
                    ),
                    Text(
                      translate("Don't show again"),
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 15.0,
                      ),
                    ),
                  ],
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Container(
                      constraints: BoxConstraints(maxWidth: 150),
                      child: ElevatedButton(
                        onPressed: isButtonLocked
                            ? null
                            : () {
                                Navigator.of(context).pop();
                                _serverModel.toggleService();
                                if (show_warning) {
                                  bind.mainSetLocalOption(
                                      key: "show-scam-warning", value: "N");
                                }
                              },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.blueAccent,
                        ),
                        child: Text(
                          isButtonLocked
                              ? "${translate("I Agree")} (${_countdown}s)"
                              : translate("I Agree"),
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13.0,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    SizedBox(width: 15),
                    Container(
                      constraints: BoxConstraints(maxWidth: 150),
                      child: ElevatedButton(
                        onPressed: () {
                          Navigator.of(context).pop();
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.blueAccent,
                        ),
                        child: Text(
                          translate("Decline"),
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13.0,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
      contentPadding: EdgeInsets.all(0.0),
    );
  }
}

class ServerInfo extends StatelessWidget {
  final model = gFFI.serverModel;
  final emptyController = TextEditingController(text: "-");

  ServerInfo({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final serverModel = Provider.of<ServerModel>(context);

    const Color colorPositive = Colors.green;
    const Color colorNegative = Colors.red;
    const double iconMarginRight = 15;
    const double iconSize = 24;
    const TextStyle textStyleHeading = TextStyle(
        fontSize: 16.0, fontWeight: FontWeight.bold, color: Colors.grey);
    const TextStyle textStyleValue =
        TextStyle(fontSize: 25.0, fontWeight: FontWeight.bold);

    void copyToClipboard(String value) {
      Clipboard.setData(ClipboardData(text: value));
      showToast(translate('Copied'));
    }

    Widget ConnectionStateNotification() {
      if (serverModel.connectStatus == -1) {
        return Row(children: [
          const Icon(Icons.warning_amber_sharp,
                  color: colorNegative, size: iconSize)
              .marginOnly(right: iconMarginRight),
          Expanded(child: Text(translate('not_ready_status')))
        ]);
      } else if (serverModel.connectStatus == 0) {
        return Row(children: [
          SizedBox(width: 20, height: 20, child: CircularProgressIndicator())
              .marginOnly(left: 4, right: iconMarginRight),
          Expanded(child: Text(translate('connecting_status')))
        ]);
      } else {
        return Row(children: [
          const Icon(Icons.check, color: colorPositive, size: iconSize)
              .marginOnly(right: iconMarginRight),
          Expanded(child: Text(translate('Ready')))
        ]);
      }
    }

    final showOneTime = serverModel.approveMode != 'click' &&
        serverModel.verificationMethod != kUsePermanentPassword;
    return PaddingCard(
        title: translate('Your Device'),
        child: Column(
          // ID
          children: [
            Row(children: [
              const Icon(Icons.perm_identity,
                      color: Colors.grey, size: iconSize)
                  .marginOnly(right: iconMarginRight),
              Text(
                translate('ID'),
                style: textStyleHeading,
              )
            ]),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Text(
                model.serverId.value.text,
                style: textStyleValue,
              ),
              IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.copy_outlined),
                  onPressed: () {
                    copyToClipboard(model.serverId.value.text.trim());
                  })
            ]).marginOnly(left: 39, bottom: 10),
            // Password
            Row(children: [
              const Icon(Icons.lock_outline, color: Colors.grey, size: iconSize)
                  .marginOnly(right: iconMarginRight),
              Text(
                translate('One-time Password'),
                style: textStyleHeading,
              )
            ]),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Text(
                !showOneTime ? '-' : model.serverPasswd.value.text,
                style: textStyleValue,
              ),
              !showOneTime
                  ? SizedBox.shrink()
                  : Row(children: [
                      IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.refresh),
                          onPressed: () => bind.mainUpdateTemporaryPassword()),
                      IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: Icon(Icons.copy_outlined),
                          onPressed: () {
                            copyToClipboard(
                                model.serverPasswd.value.text.trim());
                          })
                    ])
            ]).marginOnly(left: 40, bottom: 15),
            ConnectionStateNotification()
          ],
        ));
  }
}

class PermissionChecker extends StatefulWidget {
  const PermissionChecker({Key? key}) : super(key: key);

  @override
  State<PermissionChecker> createState() => _PermissionCheckerState();
}

class _PermissionCheckerState extends State<PermissionChecker> {
  static const _folderOptionIndent = 16.0;

  Future<void> _selectFolder() async {
    try {
      final workspace = await gFFI.dialogManager.show<bool>(
          (_, close, __) => CustomAlertDialog(
                title: Text(translate('Change Path')),
                content: Column(mainAxisSize: MainAxisSize.min, children: [
                  ListTile(
                    title: Text(translate('RustDesk storage')),
                    onTap: () => close(true),
                  ),
                  ListTile(
                    title: Text('${translate('Other folders')}…'),
                    onTap: () => close(false),
                  ),
                ]),
              ),
          backDismiss: true,
          clickMaskDismiss: true);
      if (workspace == null) return;
      if (workspace) {
        showToast(await AndroidDocuments.workspace(share: true));
        await bind.setLocalFlutterOption(
            k: 'android-file-transfer-folder-setup', v: 'Y');
        return;
      }
      final selected = await AndroidDocuments.selectFolder(share: true);
      if (selected != null) {
        await bind.setLocalFlutterOption(
            k: 'android-file-transfer-folder-setup', v: 'Y');
        showToast(AndroidDocuments.displayPath(selected['path'] as String));
      }
    } catch (error) {
      showToast(error.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final serverModel = Provider.of<ServerModel>(context);
    final hasAudioPermission = androidVersion >= 30;
    final hideStopService = isAndroid &&
        bind.mainGetBuildinOption(key: kOptionHideStopService) == 'Y';
    final allowPermChangeInAcceptWindow = option2bool(
        kOptionEnablePermChangeInAcceptWindow,
        bind.mainGetBuildinOption(
          key: kOptionEnablePermChangeInAcceptWindow,
        ));
    final permissionChangeLocked = isAndroid &&
        serverModel.clients.any((c) => !c.disconnected) &&
        !allowPermChangeInAcceptWindow;
    return PaddingCard(
        title: translate("Permissions"),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          serverModel.mediaOk && !hideStopService
              ? ElevatedButton.icon(
                      style: ButtonStyle(
                          backgroundColor:
                              MaterialStateProperty.all(Colors.red)),
                      icon: const Icon(Icons.stop),
                      onPressed: serverModel.toggleService,
                      label: Text(translate("Stop service")))
                  .marginOnly(bottom: 8)
              : SizedBox.shrink(),
          if (!hideStopService || !serverModel.mediaOk)
            PermissionRow(
                translate("Screen Capture"),
                serverModel.mediaOk,
                !serverModel.mediaOk &&
                        gFFI.userModel.userName.value.isEmpty &&
                        bind.mainGetLocalOption(key: "show-scam-warning") != "N"
                    ? () => showScamWarning(context, serverModel)
                    : serverModel.toggleService),
          PermissionRow(
            translate("Input Control"),
            serverModel.inputOk,
            serverModel.toggleInput,
          ),
          PermissionRow(
            translate("Transfer file"),
            serverModel.fileOk,
            serverModel.toggleFile,
            enabled: !permissionChangeLocked,
          ),
          if (isAndroid &&
              !bind.isDisableSettings() &&
              !bind.isOutgoingOnly() &&
              bind.mainGetBuildinOption(key: kOptionHideSecuritySetting) != 'Y')
            ListTile(
              dense: true,
              contentPadding:
                  const EdgeInsetsDirectional.only(start: _folderOptionIndent),
              title: Text(translate('Change Path')),
              trailing: const Icon(Icons.chevron_right),
              enabled: !permissionChangeLocked,
              onTap: _selectFolder,
            ),
          hasAudioPermission
              ? PermissionRow(translate("Audio Capture"), serverModel.audioOk,
                  serverModel.toggleAudio,
                  enabled: !permissionChangeLocked)
              : Row(children: [
                  Icon(Icons.info_outline).marginOnly(right: 15),
                  Expanded(
                      child: Text(
                    translate("android_version_audio_tip"),
                    style: const TextStyle(color: MyTheme.darkGray),
                  ))
                ]),
          PermissionRow(
            translate("Enable clipboard"),
            serverModel.clipboardOk,
            serverModel.toggleClipboard,
            enabled: !permissionChangeLocked,
          ),
        ]));
  }
}

class PermissionRow extends StatelessWidget {
  const PermissionRow(this.name, this.isOk, this.onPressed,
      {Key? key, this.enabled = true})
      : super(key: key);

  final String name;
  final bool isOk;
  final VoidCallback onPressed;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
        visualDensity: VisualDensity.compact,
        contentPadding: EdgeInsets.all(0),
        title: Text(name),
        value: isOk,
        onChanged: enabled
            ? (bool value) {
                onPressed();
              }
            : null);
  }
}

class ConnectionManager extends StatelessWidget {
  const ConnectionManager({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final serverModel = Provider.of<ServerModel>(context);
    return Column(
        children: serverModel.clients
            .map((client) => PaddingCard(
                title: translate(
                    client.isFileTransfer ? "Transfer file" : "Share screen"),
                titleIcon: client.isFileTransfer
                    ? Icon(Icons.folder_outlined)
                    : Icon(Icons.mobile_screen_share),
                child: Column(children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(child: ClientInfo(client)),
                      Expanded(
                          flex: -1,
                          child: client.isFileTransfer || !client.authorized
                              ? const SizedBox.shrink()
                              : IconButton(
                                  onPressed: () {
                                    gFFI.chatModel.changeCurrentKey(
                                        MessageKey(client.peerId, client.id));
                                    final bar = navigationBarKey.currentWidget;
                                    if (bar != null) {
                                      bar as BottomNavigationBar;
                                      bar.onTap!(1);
                                    }
                                  },
                                  icon: unreadTopRightBuilder(
                                      client.unreadChatMessageCount)))
                    ],
                  ),
                  client.authorized
                      ? const SizedBox.shrink()
                      : Text(
                          translate("android_new_connection_tip"),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ).marginOnly(bottom: 5),
                  client.authorized
                      ? _buildDisconnectButton(client)
                      : _buildNewConnectionHint(serverModel, client),
                  if (client.incomingVoiceCall && !client.inVoiceCall)
                    ..._buildNewVoiceCallHint(context, serverModel, client),
                ])))
            .toList());
  }

  Widget _buildDisconnectButton(Client client) {
    final disconnectButton = ElevatedButton.icon(
      style: ButtonStyle(backgroundColor: MaterialStatePropertyAll(Colors.red)),
      icon: const Icon(Icons.close),
      onPressed: () {
        bind.cmCloseConnection(connId: client.id);
        gFFI.invokeMethod("cancel_notification", client.id);
      },
      label: Text(translate("Disconnect")),
    );
    final buttons = [disconnectButton];
    if (client.inVoiceCall) {
      buttons.insert(
        0,
        ElevatedButton.icon(
          style: ButtonStyle(
              backgroundColor: MaterialStatePropertyAll(Colors.red)),
          icon: const Icon(Icons.phone),
          label: Text(translate("Stop")),
          onPressed: () {
            bind.cmCloseVoiceCall(id: client.id);
            gFFI.invokeMethod("cancel_notification", client.id);
          },
        ),
      );
    }

    if (buttons.length == 1) {
      return Container(
        alignment: Alignment.centerRight,
        child: disconnectButton,
      );
    } else {
      return Row(
        children: buttons,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
      );
    }
  }

  Widget _buildNewConnectionHint(ServerModel serverModel, Client client) {
    return Row(mainAxisAlignment: MainAxisAlignment.end, children: [
      TextButton(
          child: Text(translate("Dismiss")),
          onPressed: () {
            serverModel.sendLoginResponse(client, false);
          }).marginOnly(right: 15),
      if (serverModel.approveMode != 'password')
        ElevatedButton.icon(
            icon: const Icon(Icons.check),
            label: Text(translate("Accept")),
            onPressed: () {
              serverModel.sendLoginResponse(client, true);
            }),
    ]);
  }

  List<Widget> _buildNewVoiceCallHint(
      BuildContext context, ServerModel serverModel, Client client) {
    return [
      Text(
        translate("android_new_voice_call_tip"),
        style: Theme.of(context).textTheme.bodyMedium,
      ).marginOnly(bottom: 5),
      Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        TextButton(
            child: Text(translate("Dismiss")),
            onPressed: () {
              serverModel.handleVoiceCall(client, false);
            }).marginOnly(right: 15),
        if (serverModel.approveMode != 'password')
          ElevatedButton.icon(
              icon: const Icon(Icons.check),
              label: Text(translate("Accept")),
              onPressed: () {
                serverModel.handleVoiceCall(client, true);
              }),
      ])
    ];
  }
}

class PaddingCard extends StatelessWidget {
  const PaddingCard({Key? key, required this.child, this.title, this.titleIcon})
      : super(key: key);

  final String? title;
  final Icon? titleIcon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final children = [child];
    if (title != null) {
      children.insert(
          0,
          Padding(
              padding: const EdgeInsets.fromLTRB(0, 5, 0, 8),
              child: Row(
                children: [
                  titleIcon?.marginOnly(right: 10) ?? const SizedBox.shrink(),
                  Expanded(
                    child: Text(title!,
                        style: Theme.of(context)
                            .textTheme
                            .titleLarge
                            ?.merge(TextStyle(fontWeight: FontWeight.bold))),
                  )
                ],
              )));
    }
    return SizedBox(
        width: double.maxFinite,
        child: Card(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
          ),
          margin: const EdgeInsets.fromLTRB(12.0, 10.0, 12.0, 0),
          child: Padding(
            padding:
                const EdgeInsets.symmetric(vertical: 15.0, horizontal: 20.0),
            child: Column(
              children: children,
            ),
          ),
        ));
  }
}

class ClientInfo extends StatelessWidget {
  final Client client;
  ClientInfo(this.client);

  @override
  Widget build(BuildContext context) {
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(children: [
          Row(
            children: [
              Expanded(
                  flex: -1,
                  child: Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: _buildAvatar(context))),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(client.name, style: const TextStyle(fontSize: 18)),
                    const SizedBox(width: 8),
                    Text(client.peerId, style: const TextStyle(fontSize: 10))
                  ]))
            ],
          ),
        ]));
  }

  Widget _buildAvatar(BuildContext context) {
    final fallback = CircleAvatar(
      backgroundColor: str2color(client.name,
          Theme.of(context).brightness == Brightness.light ? 255 : 150),
      child: Text(client.name.isNotEmpty ? client.name[0] : '?'),
    );
    return buildAvatarWidget(
          avatar: client.avatar,
          size: 40,
          fallback: fallback,
        ) ??
        fallback;
  }
}

void androidChannelInit() {
  UzakPaylasimGecmisi.baslat(gFFI.serverModel);
  gFFI.setMethodCallHandler((method, arguments) {
    debugPrint("flutter got android msg,$method,$arguments");
    try {
      switch (method) {
        case "start_capture":
          {
            gFFI.dialogManager.dismissAll();
            gFFI.serverModel.updateClientState();
            break;
          }
        case "on_state_changed":
          {
            var name = arguments["name"] as String;
            var value = arguments["value"] as String == "true";
            debugPrint("from jvm:on_state_changed,$name:$value");
            gFFI.serverModel.changeStatue(name, value);
            break;
          }
        case "on_android_permission_result":
          {
            var type = arguments["type"] as String;
            var result = arguments["result"] as bool;
            AndroidPermissionManager.complete(type, result);
            break;
          }
        case "on_media_projection_canceled":
          {
            gFFI.serverModel.stopService();
            break;
          }
        case "msgbox":
          {
            var type = arguments["type"] as String;
            var title = arguments["title"] as String;
            var text = arguments["text"] as String;
            var link = (arguments["link"] ?? '') as String;
            msgBox(gFFI.sessionId, type, title, text, link, gFFI.dialogManager);
            break;
          }
        case "stop_service":
          {
            print(
                "stop_service by kotlin, isStart:${gFFI.serverModel.isStart}");
            if (gFFI.serverModel.isStart) {
              gFFI.serverModel.stopService();
            }
            break;
          }
      }
    } catch (e) {
      debugPrintStack(label: "MethodCallHandler err:$e");
    }
    return "";
  });
}

void showScamWarning(BuildContext context, ServerModel serverModel) {
  showDialog(
    context: context,
    builder: (BuildContext context) {
      return ScamWarningDialog(serverModel: serverModel);
    },
  );
}

// ---------------------------------------------------------------------------
// Uzak: Paylaş sekmesi (onaylı pano: tasarim/rustdesk-giris.html paylas()).
// P1 izle linki (UzakPaylas), P2 link sahibi bilgisi, P3 ID/parola, P4 izinler,
// P5 bekleyen istek, P6 bağlı olanlar, P7 yerel paylaşım geçmişi. Geniş ekranda iki sütun.
// Stok davranışlar korunur: servis başlat/durdur, scam uyarısı, onay kipi, sesli arama, sohbet.

/// Servis çalışmıyorsa stok başlatma akışı (scam uyarısı ya da toggleService) açılır;
/// ekran yakalama izni gelince link oluşturulup kopyalanır. Sayfa kapansa da bekler (en çok 3 dk).
class _UzakAndroidPaylas {
  static VoidCallback? _dinleyici;
  static Timer? _zaman;

  static bool get hazir =>
      gFFI.serverModel.isStart && gFFI.serverModel.mediaOk;

  static void servisiBaslat(BuildContext context) {
    final m = gFFI.serverModel;
    if (m.isStart) return;
    if (gFFI.userModel.userName.value.isEmpty &&
        bind.mainGetLocalOption(key: "show-scam-warning") != "N") {
      showScamWarning(context, m);
    } else {
      m.toggleService();
    }
  }

  static Future<void> baslat(BuildContext context) async {
    if (hazir) {
      await _olustur();
      return;
    }
    _iptal();
    final m = gFFI.serverModel;
    _dinleyici = () {
      if (hazir) {
        _iptal();
        _olustur();
      }
    };
    m.addListener(_dinleyici!);
    _zaman = Timer(const Duration(minutes: 3), _iptal);
    servisiBaslat(context);
  }

  static void _iptal() {
    if (_dinleyici != null) gFFI.serverModel.removeListener(_dinleyici!);
    _dinleyici = null;
    _zaman?.cancel();
    _zaman = null;
  }

  static Future<void> _olustur() async {
    await UzakPaylas.baslatTumEkran();
    if (UzakPaylas.durum.value.acik) UzakPaylas.kopyala();
  }
}

class _UzakPaylasSayfasi extends StatelessWidget {
  final ServerModel model;
  const _UzakPaylasSayfasi(this.model);

  @override
  Widget build(BuildContext context) {
    final p1 = _UzakP1(model);
    final p2 = const _UzakP2();
    final p3 = _UzakP3(model);
    final p4 = _UzakP4(model);
    final p5 = _UzakP5(model);
    final p6 = _UzakP6(model);
    const p7 = _UzakP7();
    return LayoutBuilder(builder: (context, c) {
      final iki = c.maxWidth >= 900;
      if (iki) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Column(children: [p1, p2, p3, p4])),
              const SizedBox(width: 18),
              Expanded(child: Column(children: [p5, p6, p7])),
            ],
          ),
        );
      }
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            child: Column(children: [p1, p2, p3, p4, p5, p6, p7]),
          ),
        ),
      );
    });
  }
}

// ---- ortak parçalar ----

class _UzakBaslik extends StatelessWidget {
  final String metin;
  final Widget? sag;
  const _UzakBaslik(this.metin, {this.sag});

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      child: Row(children: [
        Expanded(
          child: Text(metin.toUpperCase(),
              style: UzakYazi.caption(r).copyWith(letterSpacing: 0.6)),
        ),
        if (sag != null) sag!,
      ]),
    );
  }
}

class _UzakBlok extends StatelessWidget {
  final List<Widget> satirlar;
  const _UzakBlok(this.satirlar);

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    final cocuk = <Widget>[];
    for (var i = 0; i < satirlar.length; i++) {
      if (i > 0) cocuk.add(Divider(height: 1, thickness: 1, color: r.border));
      cocuk.add(satirlar[i]);
    }
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: r.surface,
        borderRadius: BorderRadius.circular(UzakKose.md),
        border: Border.all(color: r.border),
        boxShadow: UzakGolge.kart(r),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: cocuk),
    );
  }
}

class _UzakSatir extends StatelessWidget {
  final IconData? ikon;
  final Widget? onek;
  final String baslik;
  final String? alt;
  final Widget? sag;
  final VoidCallback? onTap;
  final Color? baslikRenk;
  const _UzakSatir(this.baslik,
      {this.ikon, this.onek, this.alt, this.sag, this.onTap, this.baslikRenk});

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(children: [
            if (ikon != null) ...[
              Icon(ikon, size: 20, color: r.textMuted),
              const SizedBox(width: 12),
            ],
            if (onek != null) ...[onek!, const SizedBox(width: 12)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(baslik,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: UzakYazi.body(r, renk: baslikRenk)),
                  if (alt != null && alt!.isNotEmpty)
                    Text(alt!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: UzakYazi.caption(r, renk: r.textFaint)),
                ],
              ),
            ),
            if (sag != null) ...[const SizedBox(width: 8), sag!],
          ]),
        ),
      ),
    );
  }
}

/// Küçük dolgu düğmesi (Reddet / Kabul / Ayır / sohbet).
class _UzakKucuk extends StatelessWidget {
  final String? etiket;
  final Widget? ikon;
  final Color bg;
  final Color fg;
  final VoidCallback? onPressed;
  final String? ipucu;
  const _UzakKucuk(
      {this.etiket,
      this.ikon,
      required this.bg,
      required this.fg,
      this.onPressed,
      this.ipucu});

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    Widget d = Material(
      color: bg,
      borderRadius: BorderRadius.circular(UzakKose.sm),
      child: InkWell(
        borderRadius: BorderRadius.circular(UzakKose.sm),
        onTap: onPressed,
        child: Container(
          height: 32,
          constraints: const BoxConstraints(minWidth: 40),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          child: ikon != null
              ? IconTheme(
                  data: IconThemeData(color: fg, size: 18), child: ikon!)
              : Text(etiket ?? '',
                  style: UzakYazi.caption(r, renk: fg)
                      .copyWith(fontWeight: FontWeight.w600)),
        ),
      ),
    );
    if (ipucu != null) d = Tooltip(message: ipucu!, child: d);
    return d;
  }
}

class _UzakAnahtar extends StatelessWidget {
  final bool deger;
  final ValueChanged<bool>? onChanged;
  const _UzakAnahtar(this.deger, this.onChanged);

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    return Switch(
      value: deger,
      onChanged: onChanged,
      activeColor: Colors.white,
      activeTrackColor: r.focus,
      inactiveThumbColor: r.textFaint,
      inactiveTrackColor: r.surfaceSunk,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
  }
}

Widget _uzakAvatar(BuildContext context, Client c, String ad) {
  final fallback = CircleAvatar(
    radius: 16,
    backgroundColor: str2color(
        ad, Theme.of(context).brightness == Brightness.light ? 255 : 150),
    child: Text(ad.isNotEmpty ? ad.characters.first.toUpperCase() : '?',
        style: const TextStyle(
            color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
  );
  return buildAvatarWidget(avatar: c.avatar, size: 32, fallback: fallback) ??
      fallback;
}

void _uzakKopyala(String deger) {
  Clipboard.setData(ClipboardData(text: deger));
  showToast(translate('Copied'));
}

// ---- P1 paylaşım ----

class _UzakP1 extends StatelessWidget {
  final ServerModel model;
  const _UzakP1(this.model);

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    return ValueListenableBuilder<UzakPaylasDurum>(
      valueListenable: UzakPaylas.durum,
      builder: (context, d, _) {
        final calisiyor = model.isStart && model.mediaOk;
        final izleyen = model.clients
            .where((c) =>
                c.authorized &&
                !c.disconnected &&
                UzakPaylasimGecmisi.izleMi(c))
            .map((c) => c.peerId)
            .toSet()
            .length;
        Widget icerik;
        if (!d.acik) {
          icerik = Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: r.surface,
              borderRadius: BorderRadius.circular(UzakKose.md),
              border: Border.all(color: r.border),
              boxShadow: UzakGolge.kart(r),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Icon(Icons.wifi_tethering, size: 20, color: r.accent),
                  const SizedBox(width: 10),
                  Expanded(
                      child: Text('Ekranımı paylaş', style: UzakYazi.h2(r))),
                ]),
                const SizedBox(height: 6),
                Text(
                    'Link alan kişi tarayıcıdan ekranını izler ve sesini duyar; '
                    'kontrol edemez. En çok 3 kişi.',
                    style: UzakYazi.small(r)),
                if (!model.isStart) ...[
                  const SizedBox(height: 8),
                  Row(children: [
                    Icon(Icons.info_outline, size: 16, color: r.warning),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                          'Önce ekran paylaşım servisi başlatılacak '
                          '(${translate("Service is not running")}).',
                          style: UzakYazi.caption(r, renk: r.warning)),
                    ),
                  ]),
                ],
                const SizedBox(height: 12),
                UzakDugme('Link oluştur',
                    ikon: Icons.link,
                    tur: UzakDugmeTur.birincil,
                    genis: true,
                    onPressed: () => _UzakAndroidPaylas.baslat(context)),
              ],
            ),
          );
        } else {
          final nokta = calisiyor ? r.accent : r.warning;
          final durum = calisiyor
              ? 'Ekranın paylaşılıyor · ${d.kaynak}'
              : 'Link hazır · servis çalışmıyor';
          final dugmeYuk = 40.0;
          Widget dugme(String etiket, Color bg, Color fg, VoidCallback f,
                  {Color? kenar}) =>
              Expanded(
                child: Material(
                  color: bg,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(UzakKose.sm),
                    side: kenar == null
                        ? BorderSide.none
                        : BorderSide(color: kenar),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(UzakKose.sm),
                    onTap: f,
                    child: SizedBox(
                      height: dugmeYuk,
                      child: Center(
                        child: Text(etiket,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: UzakYazi.small(r, renk: fg)
                                .copyWith(fontWeight: FontWeight.w600)),
                      ),
                    ),
                  ),
                ),
              );
          icerik = Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Color.alphaBlend(r.accentSoft, r.surface),
              borderRadius: BorderRadius.circular(UzakKose.md),
              border: Border.all(color: r.accent.withOpacity(0.35)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: nokta,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                            color: nokta.withOpacity(0.45), blurRadius: 6)
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(durum,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: UzakYazi.body(r)
                            .copyWith(fontWeight: FontWeight.w700)),
                  ),
                ]),
                if (calisiyor)
                  Padding(
                    padding: const EdgeInsets.only(left: 18, top: 2),
                    child: Text(
                        izleyen == 0
                            ? 'Henüz izleyen yok · en çok 3 kişi'
                            : '$izleyen kişi izliyor · en çok 3 kişi',
                        style: UzakYazi.caption(r)),
                  ),
                const SizedBox(height: 10),
                InkWell(
                  borderRadius: BorderRadius.circular(UzakKose.sm),
                  onTap: UzakPaylas.kopyala,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 10),
                    decoration: BoxDecoration(
                      color: r.surfaceSunk,
                      borderRadius: BorderRadius.circular(UzakKose.sm),
                    ),
                    child: Text(
                        d.link.replaceFirst(RegExp(r'^https?://'), ''),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: UzakYazi.id(r, renk: r.text)),
                  ),
                ),
                const SizedBox(height: 10),
                Row(children: [
                  calisiyor
                      ? dugme('Linki kopyala', r.accent, r.accentFg,
                          UzakPaylas.kopyala)
                      : dugme('Servisi başlat', r.accent, r.accentFg,
                          () => _UzakAndroidPaylas.servisiBaslat(context)),
                  const SizedBox(width: 8),
                  dugme('Değiştir', r.surfaceRaised, r.text, () async {
                    await UzakPaylas.baslatTumEkran();
                    UzakPaylas.kopyala();
                    showToast('Yeni link kopyalandı, eski link geçersiz');
                  }, kenar: r.border),
                  const SizedBox(width: 8),
                  dugme('Durdur', Colors.transparent, r.danger,
                      UzakPaylas.durdur,
                      kenar: r.danger.withOpacity(0.5)),
                ]),
              ],
            ),
          );
        }
        return Column(children: [
          const _UzakBaslik('Paylaşım'),
          icerik,
        ]);
      },
    );
  }
}

// ---- P2 link sahibi (bilgi: izle yalnız görüntü + ses) ----

class _UzakP2 extends StatelessWidget {
  const _UzakP2();

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    return Column(children: [
      const _UzakBaslik('Link sahibi'),
      _UzakBlok([
        _UzakSatir('Yalnız izler',
            ikon: Icons.visibility_outlined,
            alt: 'Görüntü ve ses; klavye, fare, pano ve dosya yok',
            sag: Icon(Icons.lock_outline, size: 18, color: r.textFaint)),
      ]),
    ]);
  }
}

// ---- P3 bu cihaz: ID + tek kullanımlık parola (stok ServerInfo) ----

class _UzakP3 extends StatelessWidget {
  final ServerModel model;
  const _UzakP3(this.model);

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    final showOneTime = model.approveMode != 'click' &&
        model.verificationMethod != kUsePermanentPassword;
    final id = model.serverId.value.text;
    final parola = model.serverPasswd.value.text;
    Widget ikonDugme(IconData i, String ipucu, VoidCallback f) => IconButton(
          tooltip: ipucu,
          visualDensity: VisualDensity.compact,
          icon: Icon(i, size: 20, color: r.textMuted),
          onPressed: f,
        );
    final Widget durum;
    if (model.connectStatus == -1) {
      durum = _UzakSatir(translate('not_ready_status'),
          ikon: Icons.warning_amber_rounded, baslikRenk: r.danger);
    } else if (model.connectStatus == 0) {
      durum = _UzakSatir(translate('connecting_status'),
          onek: SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2, color: r.accent)));
    } else {
      durum = _UzakSatir(translate('Ready'),
          onek: Icon(Icons.check_circle_outline, size: 20, color: r.online));
    }
    return Column(children: [
      const _UzakBaslik('Bu cihaz (ID ve parolayla bağlanma)'),
      _UzakBlok([
        _UzakSatir('ID',
            onTap: id.trim().isEmpty ? null : () => _uzakKopyala(id.trim()),
            sag: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(id,
                  style: UzakYazi.id(r, boyut: 16, renk: r.text)
                      .copyWith(fontWeight: FontWeight.w700)),
              ikonDugme(Icons.copy_outlined, translate('Copy'),
                  () => _uzakKopyala(id.trim())),
            ])),
        _UzakSatir('Tek kullanımlık parola',
            onTap: showOneTime ? () => _uzakKopyala(parola.trim()) : null,
            sag: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(showOneTime ? parola : '-',
                  style: UzakYazi.id(r, boyut: 16, renk: r.text)
                      .copyWith(fontWeight: FontWeight.w700)),
              if (showOneTime)
                ikonDugme(Icons.refresh, 'Yeni parola',
                    () => bind.mainUpdateTemporaryPassword()),
            ])),
        durum,
      ]),
    ]);
  }
}

// ---- P4 izinler (stok PermissionChecker) ----

class _UzakP4 extends StatefulWidget {
  final ServerModel model;
  const _UzakP4(this.model);

  @override
  State<_UzakP4> createState() => _UzakP4State();
}

class _UzakP4State extends State<_UzakP4> {
  bool _kayit = option2bool(kOptionEnableRecordSession,
      bind.mainGetOptionSync(key: kOptionEnableRecordSession));

  Future<void> _klasorSec() async {
    try {
      final workspace = await gFFI.dialogManager.show<bool>(
          (_, close, __) => CustomAlertDialog(
                title: Text(translate('Change Path')),
                content: Column(mainAxisSize: MainAxisSize.min, children: [
                  ListTile(
                    title: Text(translate('RustDesk storage')),
                    onTap: () => close(true),
                  ),
                  ListTile(
                    title: Text('${translate('Other folders')}…'),
                    onTap: () => close(false),
                  ),
                ]),
              ),
          backDismiss: true,
          clickMaskDismiss: true);
      if (workspace == null) return;
      if (workspace) {
        showToast(await AndroidDocuments.workspace(share: true));
        await bind.setLocalFlutterOption(
            k: 'android-file-transfer-folder-setup', v: 'Y');
        return;
      }
      final selected = await AndroidDocuments.selectFolder(share: true);
      if (selected != null) {
        await bind.setLocalFlutterOption(
            k: 'android-file-transfer-folder-setup', v: 'Y');
        showToast(AndroidDocuments.displayPath(selected['path'] as String));
      }
    } catch (error) {
      showToast(error.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    final m = widget.model;
    final hasAudioPermission = androidVersion >= 30;
    final hideStopService = isAndroid &&
        bind.mainGetBuildinOption(key: kOptionHideStopService) == 'Y';
    final allowPermChangeInAcceptWindow = option2bool(
        kOptionEnablePermChangeInAcceptWindow,
        bind.mainGetBuildinOption(
          key: kOptionEnablePermChangeInAcceptWindow,
        ));
    final kilitli = isAndroid &&
        m.clients.any((c) => !c.disconnected) &&
        !allowPermChangeInAcceptWindow;
    final klasorGoster = isAndroid &&
        !bind.isDisableSettings() &&
        !bind.isOutgoingOnly() &&
        bind.mainGetBuildinOption(key: kOptionHideSecuritySetting) != 'Y';
    final kayitSabit = isOptionFixed(kOptionEnableRecordSession);
    return Column(children: [
      const _UzakBaslik('İzin verilenler'),
      _UzakBlok([
        if (!hideStopService || !m.mediaOk)
          _UzakSatir(translate('Screen Capture'),
              ikon: Icons.screenshot_monitor_outlined,
              alt: m.mediaOk ? null : translate('Service is not running'),
              sag: _UzakAnahtar(m.mediaOk, (_) {
                if (!m.mediaOk &&
                    gFFI.userModel.userName.value.isEmpty &&
                    bind.mainGetLocalOption(key: "show-scam-warning") != "N") {
                  showScamWarning(context, m);
                } else {
                  m.toggleService();
                }
              })),
        _UzakSatir('Klavye ve fare',
            ikon: Icons.mouse_outlined,
            sag: _UzakAnahtar(m.inputOk, (_) => m.toggleInput())),
        _UzakSatir('Pano',
            ikon: Icons.content_paste,
            sag: _UzakAnahtar(
                m.clipboardOk, kilitli ? null : (_) => m.toggleClipboard())),
        _UzakSatir('Dosya aktarımı',
            ikon: Icons.folder_outlined,
            sag: _UzakAnahtar(
                m.fileOk, kilitli ? null : (_) => m.toggleFile())),
        if (klasorGoster)
          _UzakSatir(translate('Change Path'),
              ikon: Icons.drive_folder_upload_outlined,
              onTap: kilitli ? null : _klasorSec,
              sag: Icon(Icons.chevron_right, color: r.textFaint)),
        hasAudioPermission
            ? _UzakSatir('Ses',
                ikon: Icons.volume_up_outlined,
                sag: _UzakAnahtar(
                    m.audioOk, kilitli ? null : (_) => m.toggleAudio()))
            : _UzakSatir('Ses',
                ikon: Icons.volume_off_outlined,
                alt: translate('android_version_audio_tip')),
        _UzakSatir('Oturumu kaydetme',
            ikon: Icons.radio_button_checked,
            sag: _UzakAnahtar(
                _kayit,
                kayitSabit
                    ? null
                    : (v) async {
                        await bind.mainSetOption(
                            key: kOptionEnableRecordSession,
                            value: bool2option(kOptionEnableRecordSession, v));
                        if (mounted) setState(() => _kayit = v);
                      })),
      ]),
      if (kilitli)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
          child: Text('Bağlantı sürerken bazı izinler değiştirilemez.',
              style: UzakYazi.caption(r, renk: r.textFaint)),
        ),
    ]);
  }
}

// ---- P5 bekleyen istek (stok ConnectionManager onay kısmı) ----

class _UzakP5 extends StatelessWidget {
  final ServerModel model;
  const _UzakP5(this.model);

  static String _istek(Client c) {
    if (c.isFileTransfer) return 'dosya aktarmak istiyor';
    if (c.isTerminal) return 'terminal açmak istiyor';
    if (c.isViewCamera) return 'kamerayı izlemek istiyor';
    return 'kontrol etmek istiyor';
  }

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    final bekleyen =
        model.clients.where((c) => !c.authorized && !c.disconnected).toList();
    return Column(children: [
      _UzakBaslik(bekleyen.length > 1
          ? 'Bekleyen istek (${bekleyen.length})'
          : 'Bekleyen istek'),
      _UzakBlok(bekleyen.isEmpty
          ? [
              _UzakSatir('Bekleyen istek yok',
                  ikon: Icons.inbox_outlined, baslikRenk: r.textFaint)
            ]
          : bekleyen.map((c) {
              final ad = UzakPaylasimGecmisi.gorunenAd(c);
              return _UzakSatir(ad,
                  onek: _uzakAvatar(context, c, ad),
                  alt: model.approveMode == 'password'
                      ? '${_istek(c)} · parola bekleniyor'
                      : _istek(c),
                  sag: Row(mainAxisSize: MainAxisSize.min, children: [
                    _UzakKucuk(
                        etiket: 'Reddet',
                        bg: r.danger.withOpacity(0.14),
                        fg: r.danger,
                        onPressed: () => model.sendLoginResponse(c, false)),
                    if (model.approveMode != 'password') ...[
                      const SizedBox(width: 8),
                      _UzakKucuk(
                          etiket: 'Kabul',
                          bg: r.online,
                          fg: r.koyu ? const Color(0xFF06150D) : Colors.white,
                          onPressed: () => model.sendLoginResponse(c, true)),
                    ],
                  ]));
            }).toList()),
    ]);
  }
}

// ---- P6 bağlı olanlar ----

class _UzakP6 extends StatelessWidget {
  final ServerModel model;
  const _UzakP6(this.model);

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    // P2P devrinde aynı izleyicinin iki bağlantısı olur: peerId + türe göre tek satır.
    final gorulen = <String>{};
    final bagli = <Client>[];
    for (final c in model.clients.where((c) => c.authorized)) {
      final k =
          '${c.peerId}|${c.isFileTransfer}|${UzakPaylasimGecmisi.izleMi(c)}|${c.disconnected}';
      if (gorulen.add(k)) bagli.add(c);
    }
    final etkin = bagli.where((c) => !c.disconnected).length;
    final satirlar = bagli.map((c) {
      final ad = UzakPaylasimGecmisi.gorunenAd(c);
      final izle = UzakPaylasimGecmisi.izleMi(c);
      final bas = UzakPaylasimGecmisi.baslangic(c);
      final sure = bas == null
          ? ''
          : ' · ${uzakSure(DateTime.now().difference(bas).inSeconds.clamp(0, 1 << 30))}';
      final alt = c.disconnected
          ? 'bağlantı koptu'
          : '${UzakPaylasimGecmisi.durum(c)}$sure${c.inVoiceCall ? ' · sesli aramada' : ''}';
      final dugmeler = <Widget>[];
      if (!c.disconnected && c.incomingVoiceCall && !c.inVoiceCall) {
        dugmeler.addAll([
          _UzakKucuk(
              ikon: const Icon(Icons.call_end),
              ipucu: translate('Dismiss'),
              bg: r.danger.withOpacity(0.14),
              fg: r.danger,
              onPressed: () => model.handleVoiceCall(c, false)),
          if (model.approveMode != 'password')
            _UzakKucuk(
                ikon: const Icon(Icons.call),
                ipucu: translate('Accept'),
                bg: r.online,
                fg: Colors.white,
                onPressed: () => model.handleVoiceCall(c, true)),
        ]);
      }
      if (!c.disconnected && c.inVoiceCall) {
        dugmeler.add(_UzakKucuk(
            ikon: const Icon(Icons.phone_disabled),
            ipucu: translate('Stop'),
            bg: r.danger.withOpacity(0.14),
            fg: r.danger,
            onPressed: () {
              bind.cmCloseVoiceCall(id: c.id);
              gFFI.invokeMethod("cancel_notification", c.id);
            }));
      }
      if (!c.isFileTransfer && !c.disconnected) {
        dugmeler.add(_UzakKucuk(
            ikon: unreadTopRightBuilder(c.unreadChatMessageCount,
                icon: const Icon(Icons.chat_bubble_outline)),
            ipucu: translate('Chat'),
            bg: r.surfaceRaised,
            fg: r.text,
            onPressed: () {
              gFFI.chatModel.changeCurrentKey(MessageKey(c.peerId, c.id));
              final bar = navigationBarKey.currentWidget;
              if (bar != null) {
                bar as BottomNavigationBar;
                bar.onTap!(1);
              }
            }));
      }
      dugmeler.add(_UzakKucuk(
          etiket: c.disconnected ? 'Kapat' : 'Ayır',
          bg: r.danger.withOpacity(0.14),
          fg: r.danger,
          onPressed: () {
            bind.cmCloseConnection(connId: c.id);
            gFFI.invokeMethod("cancel_notification", c.id);
          }));
      final sag = Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < dugmeler.length; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          dugmeler[i],
        ]
      ]);
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(children: [
          _uzakAvatar(context, c, ad),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Flexible(
                    child: Text(ad,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: UzakYazi.body(r)),
                  ),
                  if (izle) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(
                        color: r.accentSoft,
                        borderRadius: BorderRadius.circular(UzakKose.tam),
                      ),
                      child: Text('izliyor',
                          style: UzakYazi.caption(r, renk: r.accent)
                              .copyWith(fontSize: 11)),
                    ),
                  ],
                ]),
                Text(alt,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: UzakYazi.caption(r, renk: r.textFaint)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          sag,
        ]),
      );
    }).toList();
    return Column(children: [
      _UzakBaslik('Bağlı olanlar ($etkin)'),
      _UzakBlok(satirlar.isEmpty
          ? [
              _UzakSatir('Şu an bağlı kimse yok',
                  ikon: Icons.people_outline, baslikRenk: r.textFaint)
            ]
          : satirlar),
    ]);
  }
}

// ---- P7 paylaşım geçmişi (yerel) ----

class _UzakP7 extends StatefulWidget {
  const _UzakP7();

  @override
  State<_UzakP7> createState() => _UzakP7State();
}

class _UzakP7State extends State<_UzakP7> {
  bool _tumu = false;

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    return ValueListenableBuilder<List<UzakGecmisKaydi>>(
      valueListenable: UzakPaylasimGecmisi.kayitlar,
      builder: (context, l, _) {
        final gosterilen = _tumu ? l : l.take(5).toList();
        return Column(children: [
          _UzakBaslik('Paylaşım geçmişi',
              sag: l.isEmpty
                  ? null
                  : InkWell(
                      onTap: UzakPaylasimGecmisi.temizle,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Text('Temizle',
                            style: UzakYazi.caption(r, renk: r.textFaint)),
                      ),
                    )),
          _UzakBlok([
            if (l.isEmpty)
              _UzakSatir('Henüz paylaşım yok',
                  ikon: Icons.history, baslikRenk: r.textFaint),
            ...gosterilen.map((k) => _UzakSatir(
                  '${k.ad} · ${uzakZaman(k.baslangicMs)} · ${uzakSure(k.sureSn)}',
                  sag: Text(k.tur, style: UzakYazi.small(r)),
                )),
            if (l.length > 5)
              _UzakSatir(_tumu ? 'Daha az göster' : 'Tümünü göster (${l.length})',
                  baslikRenk: r.accent,
                  onTap: () => setState(() => _tumu = !_tumu)),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('Yalnız bu cihazda tutulur (son 20).',
                  style: UzakYazi.caption(r, renk: r.textFaint)),
            ),
          ),
        ]);
      },
    );
  }
}
