namespace QueBit.Core;

/// <summary>
/// Torrent state as reported by qBittorrent. Names follow WebAPI 2.11 (qBittorrent 5.x);
/// the 4.x names <c>pausedDL</c> / <c>pausedUP</c> are mapped to StoppedDL / StoppedUP.
/// </summary>
public enum TorrentState
{
    Unknown,
    Error,
    MissingFiles,
    Uploading,
    StoppedUP,
    QueuedUP,
    StalledUP,
    CheckingUP,
    ForcedUP,
    Allocating,
    Downloading,
    MetaDL,
    ForcedMetaDL,
    StoppedDL,
    QueuedDL,
    StalledDL,
    CheckingDL,
    ForcedDL,
    CheckingResumeData,
    Moving,
}

/// <summary>Coarse bucket used for colour and label in the UI.</summary>
public enum TorrentStateKind { Downloading, Seeding, Stalled, Stopped, Queued, Checking, Moving, Error, Unknown }

public static class TorrentStates
{
    public static TorrentState Parse(string raw) => raw switch
    {
        "error" => TorrentState.Error,
        "missingFiles" => TorrentState.MissingFiles,
        "uploading" => TorrentState.Uploading,
        "stoppedUP" or "pausedUP" => TorrentState.StoppedUP,
        "queuedUP" => TorrentState.QueuedUP,
        "stalledUP" => TorrentState.StalledUP,
        "checkingUP" => TorrentState.CheckingUP,
        "forcedUP" => TorrentState.ForcedUP,
        "allocating" => TorrentState.Allocating,
        "downloading" => TorrentState.Downloading,
        "metaDL" => TorrentState.MetaDL,
        "forcedMetaDL" => TorrentState.ForcedMetaDL,
        "stoppedDL" or "pausedDL" => TorrentState.StoppedDL,
        "queuedDL" => TorrentState.QueuedDL,
        "stalledDL" => TorrentState.StalledDL,
        "checkingDL" => TorrentState.CheckingDL,
        "forcedDL" => TorrentState.ForcedDL,
        "checkingResumeData" => TorrentState.CheckingResumeData,
        "moving" => TorrentState.Moving,
        _ => TorrentState.Unknown,
    };

    extension(TorrentState s)
    {
        /// <summary>Same set as qBittorrent's <c>TorrentImpl::isDownloading()</c>.</summary>
        public bool IsDownloading => s is TorrentState.Downloading or TorrentState.MetaDL or TorrentState.ForcedMetaDL
            or TorrentState.StalledDL or TorrentState.CheckingDL or TorrentState.StoppedDL or TorrentState.QueuedDL
            or TorrentState.ForcedDL or TorrentState.Allocating;

        /// <summary>Same set as qBittorrent's <c>TorrentImpl::isUploading()</c> (seeding, not stopped).</summary>
        public bool IsSeeding => s is TorrentState.Uploading or TorrentState.StalledUP or TorrentState.CheckingUP
            or TorrentState.QueuedUP or TorrentState.ForcedUP;

        public bool IsCompleted => s is TorrentState.Uploading or TorrentState.StalledUP or TorrentState.CheckingUP
            or TorrentState.StoppedUP or TorrentState.QueuedUP or TorrentState.ForcedUP;

        public bool IsStopped => s is TorrentState.StoppedDL or TorrentState.StoppedUP;
        public bool IsQueued => s is TorrentState.QueuedDL or TorrentState.QueuedUP;
        public bool IsStalled => s is TorrentState.StalledDL or TorrentState.StalledUP;
        public bool IsChecking => s is TorrentState.CheckingDL or TorrentState.CheckingUP or TorrentState.CheckingResumeData;
        public bool IsErrored => s is TorrentState.Error or TorrentState.MissingFiles;
        public bool IsMoving => s is TorrentState.Moving;
        public bool IsFetchingMetadata => s is TorrentState.MetaDL or TorrentState.ForcedMetaDL;
        public bool IsForced => s is TorrentState.ForcedDL or TorrentState.ForcedUP or TorrentState.ForcedMetaDL;

        public TorrentStateKind Kind => s switch
        {
            TorrentState.Error or TorrentState.MissingFiles => TorrentStateKind.Error,
            TorrentState.Downloading or TorrentState.ForcedDL or TorrentState.MetaDL or TorrentState.ForcedMetaDL
                or TorrentState.Allocating => TorrentStateKind.Downloading,
            TorrentState.Uploading or TorrentState.ForcedUP or TorrentState.StalledUP => TorrentStateKind.Seeding,
            TorrentState.StalledDL => TorrentStateKind.Stalled,
            TorrentState.StoppedDL or TorrentState.StoppedUP => TorrentStateKind.Stopped,
            TorrentState.QueuedDL or TorrentState.QueuedUP => TorrentStateKind.Queued,
            TorrentState.CheckingDL or TorrentState.CheckingUP or TorrentState.CheckingResumeData => TorrentStateKind.Checking,
            TorrentState.Moving => TorrentStateKind.Moving,
            _ => TorrentStateKind.Unknown,
        };
    }
}
