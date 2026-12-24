/// The eight looks of the map: a short list of colours each. The numbers are those of the prototype.
class Look {
  const Look({
    required this.name,
    required this.land,
    required this.green,
    required this.water,
    required this.build,
    required this.road,
    required this.edge,
    required this.big,
    required this.bigEdge,
    required this.path,
    required this.rail,
    required this.text,
    required this.halo,
    required this.park,
    required this.waterText,
    required this.top,
    this.dark = false,
    this.satellite = false,
  });
  final String name, land, green, water, build, road, edge, big, bigEdge, path, rail, text, halo, park, waterText, top;
  final bool dark, satellite;

  /// A look that a person made, from its colours by name.
  factory Look.fromJson(Map<String, Object?> j) {
    String c(String k, String other) => RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch('${j[k]}') ? j[k]! as String : other;
    return Look(
      name: 'Own',
      land: c('land', calm.land),
      green: c('green', calm.green),
      water: c('water', calm.water),
      build: c('build', calm.build),
      road: c('road', calm.road),
      edge: c('edge', calm.edge),
      big: c('big', calm.big),
      bigEdge: c('bigEdge', calm.bigEdge),
      path: c('path', calm.path),
      rail: c('rail', calm.rail),
      text: c('text', calm.text),
      halo: c('halo', calm.halo),
      park: c('park', calm.park),
      waterText: c('waterText', calm.waterText),
      top: c('top', calm.top),
      dark: j['dark'] == true,
    );
  }
  Map<String, Object> toJson() => {
    'land': land, 'green': green, 'water': water, 'build': build, 'road': road, 'edge': edge, 'big': big, //
    'bigEdge': bigEdge, 'path': path, 'rail': rail, 'text': text, 'halo': halo, 'park': park, //
    'waterText': waterText, 'top': top, 'dark': dark,
  };

  static const all = [calm, bright, night, satelliteLook, paper, ink, metro, highContrast];
  static Look of(String name) => all.firstWhere((l) => l.name == name, orElse: () => calm);

  static const calm = Look(
    name: 'Calm',
    land: '#EDEFF1',
    green: '#D3E8D0',
    water: '#B9D9EE',
    build: '#E1E4E8',
    road: '#FFFFFF',
    edge: '#D9DEE4',
    big: '#FFE9B8',
    bigEdge: '#EFCB84',
    path: '#C3B7A4',
    rail: '#B8BEC7',
    text: '#38424E',
    halo: '#F7F8F9',
    park: '#3C7A46',
    top: '#ECEEF1',
    waterText: '#3F7FA8',
  );

  static const bright = Look(
    name: 'Bright',
    land: '#F6F3E8',
    green: '#B9E3A8',
    water: '#86CDF4',
    build: '#EBDCC8',
    road: '#FFFFFF',
    edge: '#E0D3BE',
    big: '#FFD257',
    bigEdge: '#E8A72B',
    path: '#D98E5F',
    rail: '#8E99A8',
    text: '#22303C',
    halo: '#FFFFFF',
    park: '#2A7A34',
    top: '#F5E9DA',
    waterText: '#0F6CA3',
  );

  static const night = Look(
    name: 'Night',
    land: '#171C24',
    green: '#1B2C27',
    water: '#0F2A3E',
    build: '#222934',
    road: '#343E4C',
    edge: '#12161D',
    big: '#56637A',
    bigEdge: '#1A202A',
    path: '#4D5662',
    rail: '#3E4858',
    text: '#C9D3DF',
    halo: '#11151B',
    park: '#7DB089',
    top: '#2D3644',
    waterText: '#6FA9CE',
    dark: true,
  );

  static const satelliteLook = Look(
    name: 'Satellite',
    land: '#26302A',
    green: '#26302A',
    water: '#1B3444',
    build: '#5B625C',
    road: 'rgba(255,255,255,.5)',
    edge: 'rgba(0,0,0,.25)',
    big: 'rgba(255,221,140,.75)',
    bigEdge: 'rgba(0,0,0,.3)',
    path: 'rgba(255,255,255,.4)',
    rail: 'rgba(255,255,255,.4)',
    text: '#FFFFFF',
    halo: '#1B231E',
    park: '#D6FFCF',
    top: '#8A8F86',
    waterText: '#CBEBFF',
    dark: true,
    satellite: true,
  );

  static const paper = Look(
    name: 'Paper',
    land: '#F1E7D3',
    green: '#CFD9AE',
    water: '#A9C7C4',
    build: '#DFC9A6',
    road: '#FBF6EA',
    edge: '#B79F78',
    big: '#E7A871',
    bigEdge: '#A9683A',
    path: '#A98A5C',
    rail: '#8B7656',
    text: '#4A3A24',
    halo: '#F6EFDF',
    park: '#5C7031',
    top: '#EAD9BC',
    waterText: '#3C6B6A',
  );

  static const ink = Look(
    name: 'Ink',
    land: '#FFFFFF',
    green: '#F1F1F1',
    water: '#111111',
    build: '#E4E4E4',
    road: '#111111',
    edge: '#FFFFFF',
    big: '#111111',
    bigEdge: '#FFFFFF',
    path: '#9A9A9A',
    rail: '#9A9A9A',
    text: '#111111',
    halo: '#FFFFFF',
    park: '#444444',
    top: '#FFFFFF',
    waterText: '#FFFFFF',
  );

  static const metro = Look(
    name: 'Metro',
    land: '#F4F5F7',
    green: '#E8F0E7',
    water: '#DCE9F2',
    build: '#ECEEF1',
    road: '#FFFFFF',
    edge: '#ECEEF1',
    big: '#FFFFFF',
    bigEdge: '#DDE1E7',
    path: '#E4E4E4',
    rail: '#C9CED6',
    text: '#6B7683',
    halo: '#F9FAFB',
    park: '#7B9A80',
    top: '#F2F3F5',
    waterText: '#7FA5BF',
  );

  static const highContrast = Look(
    name: 'High contrast',
    land: '#FFFFFF',
    green: '#BFE8BF',
    water: '#7CC4FF',
    build: '#D5D5D5',
    road: '#FFFFFF',
    edge: '#000000',
    big: '#FFD000',
    bigEdge: '#000000',
    path: '#7A3E00',
    rail: '#000000',
    text: '#000000',
    halo: '#FFFFFF',
    park: '#004D12',
    top: '#EDEDED',
    waterText: '#003A70',
  );
}
