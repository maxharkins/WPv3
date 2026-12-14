function wpLoadStageTransport()
% Build/load the small managed transport with the Windows .NET Framework SDK.
    persistent loaded
    if isequal(loaded,true),return;end
    root=fileparts(fileparts(mfilename('fullpath')));
    source=fullfile(root,'stage-service','StageTransport.cs');
    folder=fullfile(root,'stage-service','build');
    if ~isfolder(folder),mkdir(folder);end
    assembly=fullfile(folder,'WayPoint.StageTransportV2.dll');
    input=dir(source);output=dir(assembly);
    if isempty(output)||output.datenum<input.datenum
        compiler=fullfile(getenv('WINDIR'),'Microsoft.NET','Framework64','v4.0.30319','csc.exe');
        assert(isfile(compiler),'WPStage:TransportCompiler','Windows .NET Framework compiler not found: %s',compiler);
        info=System.Diagnostics.ProcessStartInfo;
        info.FileName=compiler;info.UseShellExecute=false;info.CreateNoWindow=true;
        info.RedirectStandardOutput=true;info.RedirectStandardError=true;
        info.Arguments=sprintf('/nologo /target:library /optimize+ /reference:System.Web.Extensions.dll /out:"%s" "%s"',assembly,source);
        process=System.Diagnostics.Process.Start(info);
        stdout=char(process.StandardOutput.ReadToEnd());stderr=char(process.StandardError.ReadToEnd());
        process.WaitForExit();
        assert(process.ExitCode==0,'WPStage:TransportBuild','Stage transport build failed: %s %s',stdout,stderr);
    end
    NET.addAssembly(assembly);loaded=true;
end
