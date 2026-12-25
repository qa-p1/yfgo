import '../core/point.dart';
import '../core/spot.dart';

/// A place on the way, with what belongs to it.
class FilmStop {
  const FilmStop(this.spot, {required this.at, this.come = 0, this.note = '', this.photos = const []});
  final Spot spot;

  /// Its point in the line of the chapter.
  final int at;

  /// Unix seconds, 0 when nobody knows.
  final int come;
  final String note;

  /// Names in the folder `photos`.
  final List<String> photos;
}

/// A day of a trip, or a whole ride.
class Chapter {
  const Chapter(this.title, this.line, this.stops, {this.under = '', this.quick = false});
  final String title, under;
  final List<Point> line;
  final List<FilmStop> stops;

  /// The stops are turns: said while one flies past, with no rest and no pin.
  final bool quick;
}

/// What a film flies along.
class Film {
  const Film(this.title, this.chapters);
  final String title;
  final List<Chapter> chapters;
}

/// Goes along a line at a steady pace.
class Along {
  Along(this.line) {
    var m = 0.0;
    metres.add(0);
    for (var i = 1; i < line.length; i++) {
      m += metresBetween(line[i - 1], line[i]);
      metres.add(m);
    }
  }
  final List<Point> line;

  /// From the start to each point.
  final List<double> metres = [];
  double get all => metres.last;

  /// The point after so many metres, and the number of the last point of the line before it.
  (Point, int) at(double m) {
    if (line.length < 2 || m <= 0) return (line.first, 0);
    if (m >= all) return (line.last, line.length - 1);
    var low = 0, high = metres.length - 1;
    while (high - low > 1) {
      final mid = (low + high) >> 1;
      metres[mid] <= m ? low = mid : high = mid;
    }
    final d = metres[high] - metres[low], t = d <= 0 ? 0.0 : (m - metres[low]) / d, a = line[low], b = line[high];
    return ((a.$1 + (b.$1 - a.$1) * t, a.$2 + (b.$2 - a.$2) * t), low);
  }
}
