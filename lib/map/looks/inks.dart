/// Colours of the layers that lie over a map, the same over every look. In the words of the style language.
abstract final class Inks {
  static const cycle = '#E0662B';
  static const metro = '#2F6FED', rail = '#5B6675';
  static const height = '#A8743F';
  static const stepFree = '#1F7AE0';
  static const sun = '#F2B02B', rise = '#F2902B', set_ = '#E0662B';

  /// Good, fair, moderate, poor, very poor, bad: one for each 20 of the European index.
  static const air = ['#50C9B0', '#8FCB6B', '#F0D04A', '#F0913F', '#D6455C', '#7D3C98'];

  /// One for each person who shares where they are.
  static const people = ['#E4572E', '#2F6FED', '#2BA24C', '#C2378F', '#F2A02B', '#7D3C98', '#1FA3A3', '#B5542B'];

  /// White round a dot, on every look.
  static const halo = '#ffffff';

  /// The words of the look that is shown now, and what lies round them. The style puts the colour in.
  static const words = '@words', wordsHalo = '@halo';

  // The old map: brown ink on paper.
  static const oldPaper = '#F1E7D3', oldHalo = '#F6EFDF', oldLand = '#CFD9AE', oldWater = '#A9C7C4';
  static const oldHouse = '#DFC9A6', oldEdge = '#B79F78', oldStreet = '#FBF6EA', oldRail = '#5B4A33';
  static const oldBorder = '#9A4B2E', oldWords = '#4A3A24', oldSight = '#6B4E1E', oldTown = '#2F2413';
}
