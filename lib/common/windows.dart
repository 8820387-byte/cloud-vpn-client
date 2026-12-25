import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:path/path.dart';

import 'windows_helper.dart';

class Windows {
  static Windows? _instance;
  late DynamicLibrary _shell32;
  bool _helperReplaced = false;

  Windows._internal() {
    _shell32 = DynamicLibrary.open('shell32.dll');
  }

  factory Windows() {
    _instance ??= Windows._internal();
    return _instance!;
  }

  bool runas(String command, String arguments) {
    final commandPtr = command.toNativeUtf16();
    final argumentsPtr = arguments.toNativeUtf16();
    final operationPtr = 'runas'.toNativeUtf16();

    final shellExecute = _shell32.lookupFunction<
        Int32 Function(
            Pointer<Utf16> hwnd,
            Pointer<Utf16> lpOperation,
            Pointer<Utf16> lpFile,
            Pointer<Utf16> lpParameters,
            Pointer<Utf16> lpDirectory,
            Int32 nShowCmd),
        int Function(
            Pointer<Utf16> hwnd,
            Pointer<Utf16> lpOperation,
            Pointer<Utf16> lpFile,
            Pointer<Utf16> lpParameters,
            Pointer<Utf16> lpDirectory,
            int nShowCmd)>('ShellExecuteW');

    final result = shellExecute(
      nullptr,
      operationPtr,
      commandPtr,
      argumentsPtr,
      nullptr,
      1,
    );

    calloc.free(commandPtr);
    calloc.free(argumentsPtr);
    calloc.free(operationPtr);

    commonPrint.log("windows runas: $command $arguments resultCode:$result");

    if (result < 42) {
      return false;
    }
    return true;
  }

  Future<WindowsHelperServiceStatus> checkService() async {
    final result = await Process.run('sc', ['query', appHelperService]);
    if(result.exitCode != 0){
      return WindowsHelperServiceStatus.none;
    }
    final output = result.stdout.toString();
    if (output.contains("RUNNING") && await request.pingHelper()) {
      return WindowsHelperServiceStatus.running;
    }
    return WindowsHelperServiceStatus.presence;
  }

  Future<String?> _registeredHelper() async {
    final result = await Process.run('reg', [
      'query',
      'HKLM\\SYSTEM\\CurrentControlSet\\Services\\$appHelperService',
      '/v',
      'ImagePath',
    ]);
    return result.exitCode == 0
        ? helperPathFrom(result.stdout.toString())
        : null;
  }

  Future<bool> registerService() async {
    final hash = const String.fromEnvironment('CORE_SHA256');
    if (!RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(hash)) return false;
    final status = await checkService();

    if (status == WindowsHelperServiceStatus.running) {
      return true;
    }

    var attempts = 8;
    if (status == WindowsHelperServiceStatus.presence) {
      final registered = await _registeredHelper();
      final result = await Process.run('sc', ['query', appHelperService]);
      if (registered != null &&
          equals(registered.toLowerCase(), appPath.helperPath.toLowerCase()) &&
          result.stdout.toString().contains('STOPPED')) {
        if (!runas('sc.exe', 'start $appHelperService')) return false;
      } else {
        // Once per run: a mismatched helper must never cause a restart loop,
        // and an unrelated program's service is left alone.
        if (_helperReplaced || registered == null) return false;
        final env = Platform.environment;
        if (!await canReplaceHelper(registered, appPath.helperPath, protected: [
          env['ProgramFiles'] ?? '',
          env['ProgramW6432'] ?? '',
          env['ProgramFiles(x86)'] ?? '',
        ])) {
          return false;
        }
        final command =
            replaceHelperCommand(appHelperService, appPath.helperPath);
        if (command == null) return false;
        _helperReplaced = true;
        if (!runas('cmd.exe', command)) return false;
        attempts = 25;
      }
    } else {
      final command = '/c sc create $appHelperService '
          'binPath= "${appPath.helperPath}" start= auto && sc start $appHelperService';
      if (!runas('cmd.exe', command)) return false;
    }
    for (var attempt = 0; attempt < attempts; attempt++) {
      await Future.delayed(const Duration(milliseconds: 300));
      if (await checkService() == WindowsHelperServiceStatus.running) {
        return true;
      }
    }
    return false;
  }

  Future<bool> registerTask(String appName) async {
    final taskXml = '''
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.3" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <Principals>
    <Principal id="Author">
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>HighestAvailable</RunLevel>
    </Principal>
  </Principals>
  <Triggers>
    <LogonTrigger/>
  </Triggers>
  <Settings>
    <MultipleInstancesPolicy>Parallel</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>false</AllowHardTerminate>
    <StartWhenAvailable>false</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <IdleSettings>
      <StopOnIdleEnd>false</StopOnIdleEnd>
      <RestartOnIdle>false</RestartOnIdle>
    </IdleSettings>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <Hidden>false</Hidden>
    <RunOnlyIfIdle>false</RunOnlyIfIdle>
    <WakeToRun>false</WakeToRun>
    <ExecutionTimeLimit>PT72H</ExecutionTimeLimit>
    <Priority>7</Priority>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>"${Platform.resolvedExecutable}"</Command>
    </Exec>
  </Actions>
</Task>''';
    final taskPath = join(await appPath.tempPath, "task.xml");
    await File(taskPath).create(recursive: true);
    await File(taskPath)
        .writeAsBytes(taskXml.encodeUtf16LeWithBom, flush: true);
    final commandLine = [
      '/Create',
      '/TN',
      appName,
      '/XML',
      "%s",
      '/F',
    ].join(" ");
    return runas(
      'schtasks',
      commandLine.replaceFirst("%s", taskPath),
    );
  }
}

final windows = Platform.isWindows ? Windows() : null;
