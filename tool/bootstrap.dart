import 'dart:io';

Future<void> main(List<String> args) async {
  final platforms=args.isEmpty?['android','windows']:args;
  final required=platforms.where((p)=>!File(p=='android'?'android/settings.gradle.kts':'windows/CMakeLists.txt').existsSync()).toList();
  if(required.isEmpty){await configure();return;}
  final temp=await Directory.systemTemp.createTemp('align-platform-');
  try {
    final result=await Process.run('flutter',['create','--platforms',required.join(','),'--project-name','align_notes','--org','com.twoeighthertz','--no-pub',temp.path],runInShell:Platform.isWindows);
    stdout.write(result.stdout);stderr.write(result.stderr);if(result.exitCode!=0)exit(result.exitCode);
    for(final platform in required) {
      final source=Directory('${temp.path}/$platform');
      await for(final item in source.list(recursive:true)) {
        final relative=item.path.substring(source.path.length+1),target='$platform${Platform.pathSeparator}$relative';
        if(item is Directory){await Directory(target).create(recursive:true);}
        else if(item is File&&!relative.endsWith('local.properties')){await File(target).parent.create(recursive:true);if(!await File(target).exists())await item.copy(target);}
      }
    }
    await configure();
  }finally{await temp.delete(recursive:true);}
}

Future<void> configure() async {
    final manifest=File('android/app/src/main/AndroidManifest.xml');
    if(manifest.existsSync()){var text=await manifest.readAsString();text=text.replaceAll('android:label="align_notes"','android:label="Align Notes"');await manifest.writeAsString(text);}
    final runner=File('windows/runner/main.cpp');
    if(runner.existsSync()){var text=await runner.readAsString();text=text.replaceAll('L"align_notes"','L"Align Notes"');await runner.writeAsString(text);}
    final gradle=File('android/app/build.gradle.kts');
    if(gradle.existsSync()){
      var text=await gradle.readAsString();
      const marker='// ALIGN_RELEASE_SIGNING';
      if(!text.contains(marker)) {
        final prefix='''import java.util.Properties
import java.io.FileInputStream
$marker
val alignKeyProperties = Properties()
val alignKeyFile = rootProject.file("key.properties")
if (alignKeyFile.exists()) alignKeyProperties.load(FileInputStream(alignKeyFile))
''';
        text=text.replaceFirst('android {','''android {
    signingConfigs {
        if (alignKeyFile.exists()) {
            create("alignRelease") {
                keyAlias = alignKeyProperties["keyAlias"] as String
                keyPassword = alignKeyProperties["keyPassword"] as String
                storeFile = file(alignKeyProperties["storeFile"] as String)
                storePassword = alignKeyProperties["storePassword"] as String
            }
        }
    }
''');
        text=text.replaceAll('signingConfig = signingConfigs.getByName("debug")','signingConfig = signingConfigs.getByName(if (alignKeyFile.exists()) "alignRelease" else "debug")');
        final pluginEnd=text.indexOf('\nandroid {');
        final imports='import java.util.Properties\nimport java.io.FileInputStream\n';
        final declarations=prefix.substring(imports.length);
        text='${imports}${text.substring(0,pluginEnd)}\n$declarations${text.substring(pluginEnd)}';
        await gradle.writeAsString(text);
      }
    }
    if(gradle.existsSync()){var text=await gradle.readAsString();if(!text.contains('text-recognition-korean')){text+='\ndependencies { implementation("com.google.mlkit:text-recognition-korean:16.0.1") }\n';await gradle.writeAsString(text);}}
}
