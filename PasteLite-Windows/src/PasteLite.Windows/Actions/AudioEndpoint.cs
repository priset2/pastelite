using System;
using System.Runtime.InteropServices;

namespace PasteLite.Windows.Actions;

/// <summary>CoreAudio 的主音量读写。比注册表或模拟按键可靠，也不需要管理员权限。</summary>
internal static class AudioEndpoint
{
    private const int EDataFlowRender = 0;
    private const int ERoleConsole = 0;
    private const int ClsCtxAll = 23;

    private static readonly Guid ClsidMmDeviceEnumerator = new("BCDE0395-E52F-467C-8E3D-C4579291692E");
    private static readonly Guid IidMmDeviceEnumerator = new("A95664D2-9614-4F35-A746-DE8DB63617E6");
    private static readonly Guid IidAudioEndpointVolume = new("5CDF2C82-841E-4546-9722-0CF74078229A");

    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IMMDeviceEnumerator
    {
        int EnumAudioEndpoints(int dataFlow, int stateMask, out IntPtr devices);
        int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice device);
        int GetDevice(string id, out IMMDevice device);
        int RegisterEndpointNotificationCallback(IntPtr client);
        int UnregisterEndpointNotificationCallback(IntPtr client);
    }

    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IMMDevice
    {
        int Activate(ref Guid iid, int clsCtx, IntPtr activationParams, out IntPtr interfacePointer);
        int OpenPropertyStore(int access, out IntPtr properties);
        int GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
        int GetState(out int state);
    }

    [ComImport, Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IAudioEndpointVolume
    {
        int RegisterControlChangeNotify(IntPtr notify);
        int UnregisterControlChangeNotify(IntPtr notify);
        int GetChannelCount(out uint count);
        int SetMasterVolumeLevel(float level, ref Guid context);
        int SetMasterVolumeLevelScalar(float level, ref Guid context);
        int GetMasterVolumeLevel(out float level);
        int GetMasterVolumeLevelScalar(out float level);
        int SetChannelVolumeLevel(uint channel, float level, ref Guid context);
        int SetChannelVolumeLevelScalar(uint channel, float level, ref Guid context);
        int GetChannelVolumeLevel(uint channel, out float level);
        int GetChannelVolumeLevelScalar(uint channel, out float level);
        int SetMute(bool mute, ref Guid context);
        int GetMute(out bool mute);
    }

    [DllImport("ole32.dll")]
    private static extern int CoCreateInstance(ref Guid clsid, IntPtr outer, int clsCtx, ref Guid iid, out IntPtr instance);

    private static IAudioEndpointVolume? Open()
    {
        if (!OperatingSystem.IsWindows()) return null;
        IMMDeviceEnumerator? enumerator = null;
        IMMDevice? device = null;
        try
        {
            var clsid = ClsidMmDeviceEnumerator;
            var iid = IidMmDeviceEnumerator;
            var hr = CoCreateInstance(ref clsid, IntPtr.Zero, ClsCtxAll, ref iid, out var pointer);
            if (hr != 0 || pointer == IntPtr.Zero) return null;
            enumerator = (IMMDeviceEnumerator)Marshal.GetObjectForIUnknown(pointer);
            Marshal.Release(pointer);

            if (enumerator.GetDefaultAudioEndpoint(EDataFlowRender, ERoleConsole, out device) != 0 || device is null)
                return null;

            var volumeIid = IidAudioEndpointVolume;
            if (device.Activate(ref volumeIid, ClsCtxAll, IntPtr.Zero, out var volumePointer) != 0 ||
                volumePointer == IntPtr.Zero) return null;
            return (IAudioEndpointVolume)Marshal.GetObjectForIUnknown(volumePointer);
        }
        catch
        {
            return null;
        }
        finally
        {
            if (device is not null) Marshal.ReleaseComObject(device);
            if (enumerator is not null) Marshal.ReleaseComObject(enumerator);
        }
    }

    public static double? GetVolume()
    {
        var volume = Open();
        if (volume is null) return null;
        try
        {
            var context = Guid.Empty;
            return volume.GetMasterVolumeLevelScalar(out var level) == 0 ? Math.Round(level * 100) : null;
        }
        finally { Marshal.ReleaseComObject(volume); }
    }

    public static bool SetVolume(double percent)
    {
        var volume = Open();
        if (volume is null) return false;
        try
        {
            var context = Guid.Empty;
            return volume.SetMasterVolumeLevelScalar((float)Math.Clamp(percent / 100.0, 0, 1), ref context) == 0;
        }
        finally { Marshal.ReleaseComObject(volume); }
    }

    public static bool? GetMute()
    {
        var volume = Open();
        if (volume is null) return null;
        try
        {
            var context = Guid.Empty;
            return volume.GetMute(out var mute) == 0 ? mute : null;
        }
        finally { Marshal.ReleaseComObject(volume); }
    }

    public static bool SetMute(bool mute)
    {
        var volume = Open();
        if (volume is null) return false;
        try
        {
            var context = Guid.Empty;
            return volume.SetMute(mute, ref context) == 0;
        }
        finally { Marshal.ReleaseComObject(volume); }
    }
}
