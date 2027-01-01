import 'package:logger/logger.dart';
import 'package:rxdart/rxdart.dart';
import 'package:unyo/core/di/locator.dart';
import 'package:unyo/domain/utils/episode_list.dart';

class EpisodesNotifier {
  final BehaviorSubject<EpisodeList> _episodesSubject;
  final _logger = sl<Logger>();

  EpisodesNotifier() : _episodesSubject = BehaviorSubject.seeded(EpisodeList.empty);

  // Public stream for Cubits to subscribe
  Stream<EpisodeList> get episodesStream => _episodesSubject.stream;

  void updateSelectedEpisodes(EpisodeList episodes) {
    _logger.d("JSEpisodes notifier updated with: ${episodes.length} episodes");
    _episodesSubject.add(episodes);
  }

  EpisodeList get currentEpisodes => _episodesSubject.value;

  void dispose() => _episodesSubject.close();
}