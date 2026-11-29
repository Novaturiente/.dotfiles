using Jellyfin.Data.Enums;
using MediaBrowser.Common.Configuration;
using MediaBrowser.Common.Plugins;
using MediaBrowser.Controller;
using MediaBrowser.Controller.Entities;
using MediaBrowser.Controller.Entities.TV;
using MediaBrowser.Controller.Library;
using MediaBrowser.Controller.Plugins;
using MediaBrowser.Controller.Session;
using MediaBrowser.Model.Entities;
using MediaBrowser.Model.Plugins;
using MediaBrowser.Model.Serialization;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace OneResumePerSeries;

public class Plugin : BasePlugin<BasePluginConfiguration>
{
    public Plugin(IApplicationPaths paths, IXmlSerializer xml) : base(paths, xml) { }

    public override string Name => "One Resume Per Series";

    public override Guid Id => Guid.Parse("5b0f3c9e-8a4d-4c1e-9f2a-6d7e1b3c4a51");

    public override string Description => "Starting an episode clears the resume point of the other unfinished episodes of that series.";
}

public class Registrator : IPluginServiceRegistrator
{
    public void RegisterServices(IServiceCollection services, IServerApplicationHost host)
        => services.AddHostedService<ResumeTrimmer>();
}

public class ResumeTrimmer : IHostedService
{
    private readonly ISessionManager _sessions;
    private readonly IUserDataManager _userData;
    private readonly ILibraryManager _library;
    private readonly ILogger<ResumeTrimmer> _log;

    public ResumeTrimmer(ISessionManager sessions, IUserDataManager userData, ILibraryManager library, ILogger<ResumeTrimmer> log)
    {
        _sessions = sessions;
        _userData = userData;
        _library = library;
        _log = log;
    }

    public Task StartAsync(CancellationToken ct)
    {
        _sessions.PlaybackStart += OnPlaybackStart;
        return Task.CompletedTask;
    }

    public Task StopAsync(CancellationToken ct)
    {
        _sessions.PlaybackStart -= OnPlaybackStart;
        return Task.CompletedTask;
    }

    private void OnPlaybackStart(object? sender, PlaybackProgressEventArgs e)
    {
        if (e.Item is not Episode ep || ep.SeriesId == Guid.Empty)
        {
            return;
        }

        try
        {
            foreach (var user in e.Users)
            {
                var others = _library.GetItemList(new InternalItemsQuery(user)
                {
                    IncludeItemTypes = new[] { BaseItemKind.Episode },
                    AncestorIds = new[] { ep.SeriesId },
                    IsResumable = true,
                });

                foreach (var found in others)
                {
                    // Save through the library's cached instance: SaveUserData refreshes only the object it is given.
                    var other = _library.GetItemById(found.Id) ?? found;
                    if (other.Id == ep.Id)
                    {
                        continue;
                    }

                    var data = _userData.GetUserData(user, other);
                    if (data is null || data.Played || data.PlaybackPositionTicks == 0)
                    {
                        continue;
                    }

                    data.PlaybackPositionTicks = 0;
                    _userData.SaveUserData(user, other, data, UserDataSaveReason.PlaybackProgress, CancellationToken.None);
                    _log.LogInformation("Cleared resume point of {Item} for {User}", other.Name, user.Username);
                }
            }
        }
        catch (Exception ex)
        {
            // Never break playback reporting because of this plugin.
            _log.LogError(ex, "Failed to trim resume points for series {SeriesId}", ep.SeriesId);
        }
    }
}
