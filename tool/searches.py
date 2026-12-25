"""Writes test/data/searches.json: searches in ten cities and what must be among the first three. Run from the root."""

import json
C={
'delhi':((77.2210,28.6280),'''
india gate|India Gate
indai gate|India Gate
red fort|Red Fort;Lal Quila
lal qila|Red Fort;Lal Quila
jama masjid|Jama Masjid
jantar mantar|Jantar Mantar
jantr mantr|Jantar Mantar
lodhi garden|Lodhi Gardens
lodi gardens|Lodhi Gardens
rajiv chowk|Rajiv Chowk
rajiv chowk metro|Rajiv Chowk
chandni chowk|Chandni Chowk
khan market|Khan Market
karol bagh|Karol Bagh
karol bag metro|Karol Bagh
raj ghat|Raj Ghat
rashtrapati bhavan|Rashtrapati Bhavan
president house|Rashtrapati Bhavan
new delhi railway station|New Delhi
safdarjung tomb|Safdarjung
safdarjang tomb|Safdarjung
supreme court|Supreme Court
bangla sahib|Bangla Sahib
gurudwara bangla sahib|Bangla Sahib
agrasen ki baoli|Agrasen
ugrasen ki baoli|Agrasen
national museum|National Museum
patel chowk|Patel Chowk
mandi house|Mandi House
purana qila|Purana;पुराना
national war memorial|National War Memorial
rml hospital|Ram Manohar Lohia
kashmere gate|Kashmere Gate;Kashmiri Gate
इंडिया गेट|India Gate;इंडिया गेट
hospital|=hospital
atm|=atm;bank
petrol pump|=fuel
metro station|=metro
'''),
'mumbai':((72.8330,18.9320),'''
gateway of india|Gateway of India
gatway of india|Gateway of India
csmt|CSMT;Chhatrapati Shivaji
chhatrapati shivaji terminus|Chhatrapati Shivaji
victoria terminus|Chhatrapati Shivaji;CSMT
churchgate|Churchgate
church gate station|Churchgate
wankhede stadium|Wankhede
wankhede|Wankhede
wankede stadium|Wankhede
taj mahal palace|Taj Mahal Palace
taj hotel|Taj Mahal Palace
crawford market|Crawford Market
marine lines|Marine Lines
charni road|Charni Road
girgaum chowpatty|Girgaum Chowpatty
nariman point|Nariman Point
azad maidan|Azad Maidan
oval maidan|Oval Maidan
hanging gardens|Hanging Gardens
brabourne stadium|Brabourne
kitab khana|Kitab Khana
horniman circle|Horniman
blue tokai|Blue Tokai
kfc|KFC
khyber|Khyber
state bank of india|State Bank of India
sbi|State Bank of India
hotel|=hotel;guest_house;hostel
pharmacy|=pharmacy
'''),
'bengaluru':((77.6050,12.9750),'''
cubbon park|Cubbon Park
cubon park|Cubbon Park
vidhana soudha|Vidhana Soudha
vidhan soudha|Vidhana Soudha
lalbagh|Lalbagh
lal bagh|Lalbagh
bangalore palace|Bangalore Palace
ulsoor lake|Ulsoor Lake
halasuru lake|Ulsoor Lake
majestic|Majestic
kempegowda station|Kempegowda
kanteerava stadium|Kanteerava
bangalore cantonment|Cantonment
cantonment railway station|Cantonment
karnataka high court|High Court
high court|High Court
bangalore golf course|Golf Course
race course|Race Course
holy ghost church|Holy Ghost
command hospital|Command Hospital
k c general hospital|General Hospital
kc general hospital|General Hospital
narayana netralaya|Narayana Netralaya
city union bank|City Union Bank
jayamahal palace|Jayamahal
coffee|=cafe
restaurant|=restaurant
hospital|=hospital
park|=park;garden;playground
bus stop|=bus_stop;bus_station
'''),
'london':((-0.1276,51.5072),'''
big ben|Big Ben;Elizabeth Tower
elizabeth tower|Elizabeth Tower;Big Ben
london eye|London Eye
buckingham palace|Buckingham Palace
bukingham palace|Buckingham Palace
british museum|British Museum
tate modern|Tate Modern
st pauls cathedral|St Paul's Cathedral
st paul's|St Paul's
westminster abbey|Westminster Abbey
westminister abbey|Westminster Abbey
trafalgar square|Trafalgar Square
covent garden|Covent Garden
piccadilly circus|Piccadilly Circus
picadilly circus|Piccadilly Circus
hyde park|Hyde Park
10 downing street|10 Downing Street
downing street|Downing Street
waterloo station|Waterloo
euston|Euston
national gallery|National Gallery
nelsons column|Nelson's Column
leicester square|Leicester Square
lester square|Leicester Square
marble arch|Marble Arch
horse guards|Horse Guards
royal opera house|Royal Opera House
bank of england|Bank of England
harrods|Harrods
pub|=bar
cash machine|=atm;bank
toilet|=toilets
'''),
'berlin':((13.3900,52.5170),'''
brandenburger tor|Brandenburger Tor
brandenburg gate|Brandenburger Tor;Brandenburg Gate
reichstag|Reichstag
fernsehturm|Fernsehturm;Television Tower
tv tower|Fernsehturm;Television Tower;TV Tower
checkpoint charlie|Checkpoint Charlie
berliner dom|Berliner Dom
berlin cathedral|Berliner Dom;Berlin Cathedral
museumsinsel|Museumsinsel
museum island|Museumsinsel;Museum Island
pergamonmuseum|Pergamon
pergamon museum|Pergamon
hauptbahnhof|Hauptbahnhof
berlin hbf|Hauptbahnhof
potsdamer platz|Potsdamer Platz
alexanderplatz|Alexanderplatz
friedrichstrasse|Friedrichstraße
friedrichstraße|Friedrichstraße
gendarmenmarkt|Gendarmenmarkt
topographie des terrors|Topographie des Terrors
neues museum|Neues Museum
grosser tiergarten|Tiergarten
hackescher markt|Hackescher Markt
charite|Charité
mall of berlin|Mall of Berlin
judisches museum|Jüdisches Museum;Jewish Museum
nikolaikirche|Nikolaikirche
apotheke|=pharmacy
geldautomat|=atm;bank
biergarten|=bar;restaurant
supermarkt|=supermarket;convenience
'''),
'paris':((2.3400,48.8600),'''
louvre|Louvre
musee du louvre|Louvre
notre dame|Notre-Dame
notre-dame de paris|Notre-Dame
sainte chapelle|Sainte-Chapelle
musee d'orsay|Orsay
musée d’orsay|Orsay
orsay museum|Orsay
pantheon|Panthéon
centre pompidou|Pompidou
pompidou|Pompidou
pont neuf|Pont Neuf
place vendome|Vendôme
place de la concorde|Concorde
tuileries|Tuileries
jardin du luxembourg|Luxembourg
luxembourg gardens|Luxembourg
gare de l'est|Gare de l'Est
gare saint lazare|Saint-Lazare
chatelet|Châtelet
opera garnier|Garnier
palais royal|Palais Royal
galeries lafayette|Galeries Lafayette
galerie lafayete|Galeries Lafayette
hotel de ville|Hôtel de ville
bastille|Bastille
republique|République
conciergerie|Conciergerie
boulangerie|=bakery
pharmacie|=pharmacy
distributeur|=atm;bank
'''),
'newyork':((-73.9857,40.7484),'''
empire state building|Empire State Building
empire state|Empire State
times square|Times Square
grand central|Grand Central
grand central station|Grand Central
penn station|Penn Station;Pennsylvania Station
pen station|Penn Station;Pennsylvania Station
flatiron building|Flatiron
flat iron|Flatiron
bryant park|Bryant Park
madison square garden|Madison Square Garden
msg|Madison Square Garden
moma|MoMA;Museum of Modern Art
museum of modern art|MoMA;Museum of Modern Art
rockefeller center|Rockefeller
rockerfeller center|Rockefeller
high line|High Line
union square|Union Square
washington square park|Washington Square Park
columbus circle|Columbus Circle
carnegie hall|Carnegie Hall
radio city|Radio City
st patricks cathedral|Patrick
united nations|United Nations
port authority|Port Authority
richard rodgers theatre|Richard Rodgers
little island|Little Island
stonewall|Stonewall
drugstore|=pharmacy
gas station|=fuel
subway station|=metro;train
'''),
'tokyo':((139.7600,35.6810),'''
tokyo station|東京;Tokyo
東京駅|東京;Tokyo
皇居|皇居;Imperial
imperial palace|皇居;Imperial
日本橋|日本橋;Nihombashi;Nihonbashi
nihonbashi|日本橋;Nihombashi;Nihonbashi
有楽町|有楽町;Yurakucho;Yūrakuchō
yurakucho|有楽町;Yurakucho;Yūrakuchō
銀座|銀座;Ginza
ginza|銀座;Ginza
ginza station|銀座;Ginza
大手町|大手町;Otemachi;Ōtemachi
otemachi|大手町;Otemachi;Ōtemachi
丸の内|丸の内;Marunouchi
marunouchi|丸の内;Marunouchi
日比谷公園|日比谷公園;Hibiya Park
hibiya park|日比谷公園;Hibiya Park
三越|三越;Mitsukoshi
歌舞伎座|歌舞伎座;Kabukiza;Kabuki
kabukiza|歌舞伎座;Kabukiza;Kabuki
starbucks|スターバックス;Starbucks
スターバックス|スターバックス;Starbucks
セブンイレブン|セブン;7-Eleven
7 eleven|セブン;7-Eleven
ローソン|ローソン;Lawson
kyobashi|京橋;Kyobashi;Kyōbashi
京橋|京橋;Kyobashi;Kyōbashi
convenience store|=convenience
コンビニ|=convenience
ラーメン|=restaurant;fast_food
'''),
'nairobi':((36.8219,-1.2864),'''
uhuru park|Uhuru Park
central park|Central Park
city park|City Park
nairobi national museum|Nairobi National Museum
national museum|National Museum
kenyatta hospital|Kenyatta National Hospital
kenyatta national hospital|Kenyatta National Hospital
knh|Kenyatta National Hospital
university of nairobi|University of Nairobi
uon|University of Nairobi
wilson airport|Wilson Airport
sarit centre|Sarit
sarit center|Sarit
holy family basilica|Holy Family
aga khan hospital|Aga Khan
aga khan university hospital|Aga Khan
mp shah hospital|Shah
mcmillan library|McMillan
mc millan library|McMillan
kenya national archives|National Archives
national archives|National Archives
kenya national theatre|National Theatre
nairobi arboretum|Arboretum
arboretum|Arboretum
royal nairobi golf club|Royal Nairobi Golf
jomo kenyatta library|Jomo Kenyatta Memorial Library
petrol station|=fuel
supermarket|=supermarket;convenience
matatu|=bus_stop;bus_station
chemist|=pharmacy
'''),
'saopaulo':((-46.6560,-23.5610),'''
masp|Museu de Arte de São Paulo;MASP
museu de arte de sao paulo|Museu de Arte de São Paulo;MASP
catedral da se|Catedral da Sé
praca da se|Praça da Sé
teatro municipal|Teatro Municipal
theatro municipal|Teatro Municipal
edificio copan|Copan
copan|Copan
edificio italia|Itália
galeria do rock|Galeria do Rock
parque trianon|Trianon
trianon|Trianon
sirio libanes|Sírio
hospital das clinicas|Hospital das Clínicas
albert einstein|Albert Einstein
praca da republica|República
largo do arouche|Largo do Arouche
mackenzie|Mackenzie
itau cultural|Itaú Cultural
beneficencia portuguesa|Beneficência Portuguesa
edificio martinelli|Martinelli
shopping patio paulista|Pátio Paulista
incor|Incor
monumento as bandeiras|Bandeiras
farmacia|=pharmacy
padaria|=bakery
posto de gasolina|=fuel
'''),
}
out=[]
for c,(at,q) in C.items():
    for l in q.strip().split('\n'):
        a,b=l.split('|',1)
        d={'city':c,'q':a}
        if b[0]=='=': d['kinds']=b[1:].split(';')
        else: d['names']=b.split(';')
        out.append(d)
print(len(out))
json.dump({'cities':{c:list(a) for c,(a,_) in C.items()},'searches':out},open('test/data/searches.json','w'),ensure_ascii=False,indent=0)
