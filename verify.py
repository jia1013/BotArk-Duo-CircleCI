import plistlib,sys,zipfile

def check(ok,reason):
    if not ok: raise SystemExit('Invalid IPA: '+reason)

path,bundle=sys.argv[1:]
prefix='Payload/BotArk.app/'
check(zipfile.is_zipfile(path),'not a zip')
with zipfile.ZipFile(path) as z:
    check(z.testzip() is None,'CRC')
    check(prefix+'Info.plist' in z.namelist(),'missing Info.plist')
    info=plistlib.loads(z.read(prefix+'Info.plist'))
    check(info['CFBundleIdentifier']==bundle,'bundle ID')
    check(info['CFBundleExecutable']=='BotArk','executable name')
    check(info['DTPlatformName']=='iphoneos' and 1 in info['UIDeviceFamily'],'not an iPhone build')
    check(int(info['DTSDKName'].replace('iphoneos','').split('.')[0])>=27,'SDK too old')
    check(prefix+'embedded.mobileprovision' not in z.namelist(),'profile present')
    check(prefix+'_CodeSignature/CodeResources' not in z.namelist(),'signature present')
    for asset in ['BotArk','Assets.car']+info.get('UIAppFonts',[]):
        check(prefix+asset in z.namelist() and z.getinfo(prefix+asset).file_size>0,asset)
    print('Validated:',bundle,info['DTSDKName'])
