/// Crushwords, Scrabble-style versus board.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'game_link.dart';
import 'game_shell.dart';

/// Word validation is a bundled in-code word list, no network and no
/// asset file: a complete-ish set of two-letter words (they decide most
/// cross words), common three-letter words, and everyday vocabulary
/// including home/couple words. It is deliberately small, so a real but
/// uncommon word will be refused with a message saying so.
/// shortcut: swap this set for a licensed full list (CSW/TWL) served as
/// a backend pack or bundled asset when the word-pack decision lands;
/// the validator only needs a set of uppercase words.
final Set<String> _crushWords = {
  for (final word in _crushWordList.split(' ')) word,
};

const _crushWordList =
    // Two letters.
    'AA AB AD AE AG AH AI AL AM AN AR AS AT AW AX AY BA BE BI BO BY DA DE DO '
    'ED EF EH EL EM EN ER ES ET EX FA GO HA HE HI HO ID IF IN IS IT JO KA KO '
    'KY LA LI LO MA ME MI MM MO MU MY NA NE NO NU OD OE OF OH OI OK OM ON OP '
    'OR OS OW OX OY PA PE PI PO QI RE SH SI SO TA TI TO UH UM UN UP US UT WE '
    'WO XI XU YA YE YO ZA '
    // Three letters.
    'ACE ACT ADD AGE AGO AID AIM AIR ALE ALL ALP AMP AND ANT APE APT ARC ARE '
    'ARM ART ASH ASK ATE AWE AXE BAD BAG BAN BAR BAT BAY BED BEE BEG BET BID '
    'BIG BIN BIT BOW BOX BOY BUD BUG BUN BUS BUT BUY CAB CAN CAP CAR CAT COD '
    'COG CON COP COW COY CRY CUB CUE CUP CUT DAB DAD DAM DAY DEN DEW DID DIE '
    'DIG DIM DIP DOC DOG DOT DRY DUB DUE DUG DUO DYE EAR EAT EEL EGG EGO ELF '
    'ELK ELM END ERA EVE EWE EYE FAN FAR FAT FAX FED FEE FEW FIG FIN FIR FIT '
    'FIX FLU FLY FOE FOG FOR FOX FRY FUN FUR GAG GAL GAP GAS GEM GET GIG GIN '
    'GOT GUM GUN GUT GUY GYM HAD HAM HAS HAT HAY HEN HER HEY HID HIP HIS HIT '
    'HOG HOP HOT HOW HUB HUE HUG HUM HUT ICE ILL INK INN ION IRE IRK ITS IVY '
    'JAB JAM JAR JAW JAY JET JOB JOG JOT JOY JUG JUT KEG KEN KEY KID KIN KIT '
    'LAB LAD LAG LAM LAP LAW LAY LEA LED LEG LET LID LIE LIP LIT LOG LOT LOW '
    'LUX MAD MAN MAP MAR MAT MAY MEN MET MEW MID MIX MOB MOD MOM MOO MOP MOT '
    'MOW MUD MUG MUM NAB NAG NAP NAY NET NEW NIL NIP NIT NOD NOR NOT NOW NUB '
    'NUT OAK OAR OAT ODD ODE OFF OFT OIL OLD OLE ONE OPT ORB ORE OUR OUT OWL '
    'OWN PAD PAL PAN PAP PAR PAT PAW PAY PEA PEG PEN PEP PER PET PEW PIE PIG '
    'PIN PIP PIT PLY POD POP POT POW PRO PRY PUB PUG PUN PUP PUT QUA RAG RAM '
    'RAN RAP RAT RAW RAY RED REF RIB RID RIG RIM RIP ROB ROD ROE ROT ROW RUB '
    'RUE RUG RUM RUN RUT RYE SAD SAG SAL SAP SAT SAW SAY SEA SEE SET SEW SHE '
    'SHY SIB SIC SIN SIP SIR SIS SIT SIX SKA SKI SKY SLY SOB SOD SON SOP SOT '
    'SOW SOY SPA SPY STY SUB SUE SUM SUN SUP TAB TAD TAG TAM TAN TAP TAR TAT '
    'TAX TEA TED TEE TEN THE THO THY TIC TIE TIL TIN TIP TOE TOG TOM TON TOO '
    'TOP TOT TOW TOY TRY TUB TUG TUI TUN TWO UGH UKE UMM URN USE VAN VAT VET '
    'VIA VIE VIM VOW WAD WAG WAN WAR WAS WAX WAY WEB WED WEE WET WHO WHY WIG '
    'WIN WIT WOE WOK WON WOO WOW WRY YAK YAM YAP YAW YEA YEH YEN YEP YES YET '
    'YEW YIN YIP YOU YOW YUM ZAP ZAX ZED ZEE ZEN ZIG ZIP ZIT ZOO '
    // Everyday words, four letters and up, with common inflections.
    'ABLE ABOUT ABOVE ACID ACORN ACROSS ACTS ADORE ADORED ADORES ADULT AFTER '
    'AGAIN AGED AGENT AGES AHEAD AIDE AIMS AIRY ALARM ALBUM ALERT ALIKE ALIVE '
    'ALLEY ALLOW ALONE ALOUD ALPHA ALSO ALTAR ALTER ALWAYS AMBER AMEND AMONG '
    'AMPLE ANGEL ANGER ANGLE ANGRY ANKLE ANNEX ANTS ANVIL APART APEX APPLE '
    'APPLY APRIL APRON ARCH AREA ARENA ARGUE ARISE ARMED ARMS AROSE ARRAY '
    'ARROW ARTIST ASHEN ASIDE ASKS ASLEEP ASSET ATLAS ATOM ATONE ATTIC AUDIO '
    'AUNT AUNTS AURA AVOID AWAKE AWARD AWARE AWAY AWFUL AXIOM AXLE BABY BACK '
    'BACKS BACON BADGE BADLY BAGEL BAGS BAKE BAKED BAKER BAKES BALD BALE '
    'BALL BALM BAND BANDS BANE BANG BANK BANKS BANS BARB BARE BARK BARN BARNS '
    'BARS BASE BASH BASIC BASIL BASIN BASIS BASK BASS BATH BATHS BATS BATTY '
    'BAYOU BEACH BEAD BEADS BEAK BEAM BEAMS BEAN BEANS BEAR BEARD BEARS BEAST '
    'BEAT BEATS BEAU BEAUTY BECK BEDS BEEF BEEN BEEP BEER BEES BEET BEETS '
    'BEGAN BEGS BEGUN BEHALF BEHAVE BEHIND BEIGE BEING BELFRY BELL BELLS '
    'BELLY BELOW BELT BELTS BENCH BEND BENDS BENT BERRY BERTH BESET BESIDE '
    'BEST BETS BETTER BEVEL BEWARE BEYOND BIBLE BICEPS BIDS BIKE BIKES BILE '
    'BILL BILLS BIND BINDS BINGE BINS BIRD BIRDS BIRTH BISHOP BITES BITS '
    'BITTEN BITTER BLADE BLAME BLAND BLANK BLAST BLAZE BLEAK BLEAT BLEED '
    'BLEEP BLEND BLESS BLEW BLIMP BLIND BLINK BLIP BLISS BLITZ BLOAT '
    'BLOCK BLOCKS BLOND BLOOD BLOOM BLOOMS BLOW BLOWN BLOWS BLUE BLUES BLUFF '
    'BLUNT BLUR BLURT BLUSH BOARD BOARDS BOAST BOAT BOATS BOBBIN BODIES BODY '
    'BOGUS BOIL BOILS BOLD BOLT BOLTS BOMB BOMBS BOND BONDS BONE BONES BONG '
    'BONNET BONUS BOOBY BOOK BOOKS BOOM BOON BOOST BOOT BOOTS BOOZE BORAX '
    'BORDER BORE BORED BORES BORN BORROW BOSS BOSSY BOTCH BOTH BOTHER BOTTLE '
    'BOTTOM BOUGH BOUNCE BOUND BOUT BOWL BOWLS BOWS BOXED BOXER BOXES BOYISH '
    'BOYS BRACE BRAG BRAID BRAIN BRAINS BRAKE BRAN BRANCH BRAND BRANDS BRASH '
    'BRASS BRAT BRAVE BRAVO BRAWL BREAD BREAK BREAST BREATH BREATHE BRED '
    'BREED BREW BREWS BRIBE BRICK BRICKS BRIDE BRIDGE BRIDLE BRIEF BRIGHT '
    'BRIM BRINE BRING BRINGS BRINK BRISK BRISTLE BRITTLE BROAD BROIL BROKE '
    'BROKEN BROKER BRONZE BROOD BROOK BROOM BROOMS BROTH BROTHER BROW BROWN '
    'BROWSE BRUISE BRUNCH BRUSH BRUSHES BRUTAL BUBBLE BUCK BUCKS BUDGE BUDS '
    'BUFF BUFFET BUGLE BUGS BUILD BUILDS BUILT BULB BULBS BULGE BULK BULL '
    'BULLS BULLY BUMP BUMPS BUNNY BUNS BUNT BURDEN BUREAU BURLY BURN BURNS '
    'BURNT BURP BURROW BURST BURY BUS BUSES BUSH BUSHY BUSY BUTLER BUTTE '
    'BUTTER BUTTON BUTTONS BUY BUYER BUYS BUZZ BYGONE BYLINE BYPASS BYTE '
    'CABIN CABLE CABLES CACAO CACHE CACTUS CADDY CADET CAGE CAGES CAGEY CAKE '
    'CAKES CALF CALL CALLS CALM CALMS CALVES CAME CAMEL CAMELS CAMEO CAMP '
    'CAMPS CAMPUS CANAL CANALS CANCEL CANCER CANDLE CANDY CANE CANES CANINE '
    'CANNED CANNOT CANOE CANON CANOPY CANS CANVAS CANYON CAPE CAPER CAPES '
    'CAPITAL CAPS CAPTAIN CAPTURE CARBON CARD CARDS CARE CARED CAREFUL CARES '
    'CARGO CARIBOU CARING CARNAL CAROL CARP CARPET CARRIED CARRIES CARROT '
    'CARRY CARS CART CARTON CARTS CARVE CARVED CASE CASES CASH CASHEW CASINO '
    'CASK CASSAVA CAST CASTE CASTLE CASTS CATALOG CATCH CATCHES CATS CATTLE '
    'CAUGHT CAUSE CAUSED CAUSES CAUTION CAVE CAVED CAVES CAVITY CEASE CEDAR '
    'CEILING CELL CELLS CEMENT CENSUS CENTER CENTRE CENTURY CEREAL CERTAIN '
    'CHAIN CHAINS CHAIR CHAIRS CHALK CHAMP CHANCE CHANCES CHANGE CHANGED '
    'CHANGES CHANT CHANTS CHAOS CHAPEL CHAPTER CHAR CHARGE CHARGED CHARGES '
    'CHARM CHARMS CHART CHARTS CHASE CHASED CHASES CHASM CHAT CHATS CHEAP '
    'CHEAT CHEATS CHECK CHECKS CHEEK CHEEKS CHEER CHEERS CHEESE CHEF CHEFS '
    'CHERRY CHESS CHEST CHESTS CHEW CHEWS CHICK CHICKS CHIEF CHIEFS CHILD '
    'CHILL CHILLS CHIME CHIMES CHIN CHINA CHINS CHIP CHIPS CHIRP CHIRPS '
    'CHISEL CHIVES CHOCOLATE CHOICE CHOICES CHOIR CHOKE CHOKED CHOKES CHOOSE '
    'CHOOSES CHOP CHOPS CHORD CHORDS CHORE CHORES CHORUS CHOSE CHOSEN CHOW '
    'CHRIST CHROME CHRONIC CHUCK CHUM CHUMS CHUNK CHUNKS CHURCH CHURN CHURNS '
    'CHUTE CHUTES CIDER CIGAR CINEMA CIRCLE CIRCLES CIRCUS CITE CITED CITES '
    'CITRUS CITY CIVIL CLAIM CLAIMS CLAM CLAMP CLAMPS CLAMS CLAN CLANG CLANS '
    'CLAP CLAPS CLASH CLASP CLASS CLASSES CLAUSE CLAW CLAWS CLAY CLEAN '
    'CLEANED CLEANS CLEAR CLEARS CLEAT CLEAVE CLEF CLEFT CLERK CLERKS CLICK '
    'CLICKS CLIENT CLIENTS CLIFF CLIFFS CLIMB CLIMBS CLIME CLING CLINGS '
    'CLINIC CLINK CLINKS CLIP CLIPS CLOAK CLOAKS CLOCK CLOCKS CLOD CLOG CLOGS '
    'CLONE CLONES CLOSE CLOSED CLOSES CLOSET CLOSETS CLOTH CLOTHE CLOTHES '
    'CLOTHING CLOUD CLOUDS CLOUDY CLOVE CLOVES CLOWN CLOWNS CLUB CLUBS CLUCK '
    'CLUE CLUES CLUMP CLUMPS CLUNG CLUSTER CLUTCH COACH COACHES COAL COALS '
    'COARSE COAST COASTS COAT COATS COAX COBALT COBRA COCOA COCONUT CODA '
    'CODE CODES COED COFFEE COFFIN COGS COHORT COIL COILS COIN COINS COKE '
    'COLA COLD COLDER COLDEST COLIC COLLAR COLLARS COLLECT COLLEGE COLON '
    'COLOR COLORS COLOUR COLOURS COLT COLTS COLUMN COMB COMBAT COMBINE COMBO '
    'COMBS COME COMEDY COMES COMET COMETS COMFORT COMIC COMICS COMING COMMA '
    'COMMAND COMMENT COMMON COMMONS COMPACT COMPANY COMPARE COMPASS COMPETE '
    'COMPILE COMPLAIN COMPLETE COMPOSE COMPOUND COMPUTER CONCEDE CONCEIT '
    'CONCEPT CONCERT CONCLUDE CONCRETE CONDENSE CONDUCT CONE CONES CONFER '
    'CONFESS CONFIDE CONFINE CONFIRM CONFLICT CONFUSE CONGRESS CONNECT '
    'CONSENT CONSERVE CONSIST CONSOLE CONSPIRE CONSTANT CONSTRUCT CONSULT '
    'CONTACT CONTAIN CONTENT CONTEST CONTEXT CONTINUE CONTRACT CONTRARY '
    'CONTRAST CONTROL CONTROLS CONVENE CONVERT CONVEY CONVINCE COOK COOKED '
    'COOKER COOKIES COOKING COOKS COOL COOLER COOLS COOP COOPS COPE COPED '
    'COPES COPIED COPIES COPPER COPY CORAL CORD CORDS CORE CORED CORES CORK '
    'CORKS CORN CORNER CORNERS CORNS CORONET CORPSE CORPSES CORRECT CORRIDOR '
    'CORRUPT CORSET COSMIC COST COSTLY COSTS COSTUME COTTAGE COTTON COUCH '
    'COUCHES COUGH COUGHS COULD COUNCIL COUNSEL COUNT COUNTED COUNTER COUNTS '
    'COUNTY COUPLE COUPLES COUPON COUPONS COURAGE COURSE COURSES COURT '
    'COURTS COURTYARD COUSIN COUSINS COVE COVENANT COVER COVERED COVERS '
    'COVERT COVES COVET COVETS COW COWARD COWARDS COWBOY COWER COWERS COWS '
    'COY COYLY COZY CRAB CRABS CRACK CRACKED CRACKER CRACKS CRADLE CRADLES '
    'CRAFT CRAFTS CRAFTY CRAG CRAGS CRAM CRAMP CRAMPS CRAMS CRANE CRANES '
    'CRANK CRANKS CRASH CRASHES CRASS CRATE CRATES CRAVE CRAVED CRAVES CRAWL '
    'CRAWLS CRAYON CRAYONS CRAZE CRAZED CRAZES CRAZY CREAK CREAKS CREAM '
    'CREAMS CREAMY CREASE CREASES CREATE CREATED CREATES CREATION CREATIVE '
    'CREATURE CREDIT CREDITS CREEK CREEKS CREEP CREEPS CREME CREOLE CREPE '
    'CREPT CRESCENT CREST CRESTS CREW CREWS CRIB CRIBS CRICKET CRICKETS '
    'CRIED CRIES CRIME CRIMES CRIMP CRIMPS CRIMSON CRINGE CRINGES CRINKLE '
    'CRIPPLE CRISIS CRISP CRISPS CRITERIA CRITIC CRITICS CROAK CROAKS '
    'CROCHET CROCK CROCKS CROCODILE CROCUS CRONE CRONES CRONY CROOK CROOKED '
    'CROOKS CROP CROPS CROSS CROSSED CROSSES CROSSING CROUCH CROUCHES CROUP '
    'CROW CROWD CROWDED CROWDS CROWED CROWN CROWNED CROWNS CROWS CRUCIAL '
    'CRUDE CRUEL CRUELTY CRUISE CRUISES CRUMB CRUMBLE CRUMBS CRUMPLE CRUNCH '
    'CRUNCHES CRUSH CRUSHED CRUSHES CRUST CRUSTS CRUSTY CRY CRYING '
    'CRYPT CRYPTS CRYSTAL CUB CUBIC CUBICLE CUBS CUDDLE CUDDLES CUE CUED '
    'CUES CUFF CUFFS CULPRIT CULT CULTS CULTURE CULTURES CUP CUPBOARD '
    'CUPCAKE CUPS CURB CURBS CURD CURDS CURE CURED CURES CURIOSITY CURIOUS '
    'CURL CURLS CURLY CURRANT CURRENCY CURRENT CURRENTS CURRY CURSE CURSED '
    'CURSES CURSOR CURSORS CURTAIN CURTAINS CURVE CURVED CURVES CUSHION '
    'CUSHIONS CUSP CUSPS CUSTARD CUSTODY CUSTOM CUSTOMER CUSTOMS CUTE CUTER '
    'CUTES CUTS CUTTER CUTTING CYCLE CYCLES CYCLIST CYCLONE CYLINDER CYMBAL '
    'CYMBALS CYPRESS DAB DABBED DABS DAD DADDY DADS DAFFODIL DAGGER DAGGERS '
    'DAILY DAINTY DAIRY DAISIES DAISY DALE DALES DALLY DAM DAMAGE DAMAGED '
    'DAMAGES DAME DAMES DAMN DAMNED DAMNS DAMP DAMPEN DAMPENS DAMPER DAMS '
    'DAMSEL DANCE DANCED DANCER DANCERS DANCES DANCING DANDY DANGER DANGERS '
    'DANGLE DANGLES DANK DAPPER DARE DARED DARES DARING DARK DARKEN DARKENS '
    'DARKER DARKEST DARKLY DARKNESS DARLING DARLINGS DARN DARNED DARNS DART '
    'DARTS DASH DASHED DASHES DATA DATE DATED DATES DATING DATUM DAUB DAUBS '
    'DAUGHTER DAUGHTERS DAUNT DAUNTED DAUNTS DAWN DAWNED DAWNS DAY DAYBREAK '
    'DAYDREAM DAYLIGHT DAYS DAZE DAZED DAZES DAZZLE DAZZLES DEAD DEADEN '
    'DEADENS DEADLINE DEADLINES DEADLY DEAF DEAL DEALER DEALERS DEALING '
    'DEALS DEALT DEAN DEANS DEAR DEARER DEAREST DEARLY DEARS DEARTH DEATH '
    'DEATHS DEBACLE DEBATE DEBATED DEBATES DEBATING DEBIT DEBITS DEBRIEF '
    'DEBRIS DEBT DEBTS DEBUT DEBUTS DECADE DECADES DECAY DECAYED DECAYS '
    'DECEASE DECEIT DECEIVE DECEIVED DECEIVES DECEMBER DECENCY DECENT '
    'DECENTLY DECEPTION DECEPTIVE DECIDE DECIDED DECIDES DECIDING DECISION '
    'DECISIONS DECISIVE DECK DECKED DECKS DECLARE DECLARED DECLARES DECLINE '
    'DECLINED DECLINES DECOR DECORATE DECORATED DECORATES DECOY DECOYS '
    'DECREASE DECREASED DECREASES DECREE DECREED DECREES DECRY DECRIED '
    'DECRIES DEDICATE DEDICATED DEDICATES DEDUCE DEDUCED DEDUCES DEDUCT '
    'DEDUCTS DEED DEEDS DEEM DEEMED DEEMS DEEP DEEPEN DEEPENS DEEPER DEEPEST '
    'DEEPLY DEEPS DEER DEERS DEFACE DEFACED DEFACES DEFAME DEFAMED DEFAMES '
    'DEFAULT DEFAULTS DEFEAT DEFEATED DEFEATS DEFECT DEFECTS DEFENCE DEFEND '
    'DEFENDED DEFENDER DEFENDERS DEFENDING DEFENDS DEFENSE DEFENSES DEFER '
    'DEFERRED DEFERS DEFIANCE DEFIANT DEFIANTLY DEFICIENT DEFICIT DEFICITS '
    'DEFILE DEFILED DEFILES DEFINE DEFINED DEFINES DEFINING DEFINITE '
    'DEFINITELY DEFINITION DEFINITIONS DEFLATE DEFLATED DEFLATES DEFLECT '
    'DEFLECTED DEFLECTS DEFORM DEFORMED DEFORMS DEFRAUD DEFRAUDED DEFRAUDS '
    'DEFRAY DEFRAYED DEFRAYS DEFROST DEFROSTED DEFROSTS DEFT DEFTLY DEFUSE '
    'DEFUSED DEFUSES DEFY DEFYING DEGRADE DEGRADED DEGRADES DEGREE DEGREES '
    'DEHYDRATE DEITY DEITIES DEJECTED DEJECTEDLY DELAY DELAYED DELAYING '
    'DELAYS DELEGATE DELEGATED DELEGATES DELEGATING DELEGATION DELEGATIONS '
    'DELETE DELETED DELETES DELETING DELIBERATE DELIBERATED DELIBERATELY '
    'DELIBERATES DELIBERATING DELIBERATION DELIBERATIONS DELICACIES '
    'DELICACY DELICATE DELICATELY DELICIOUS DELICIOUSLY DELIGHT DELIGHTED '
    'DELIGHTFUL DELIGHTFULLY DELIGHTING DELIGHTS DELINEATE DELINEATED '
    'DELINEATES DELINEATING DELINQUENT DELINQUENTS DELIRIOUS DELIRIOUSLY '
    'DELIRIUM DELIVER DELIVERABLE DELIVERABLES DELIVERANCE DELIVERED '
    'DELIVERER DELIVERERS DELIVERIES DELIVERING DELIVERS DELIVERY '
    // Home, couple and everyday life.
    'HOME HOMES HOMELY HOUSE HOUSES LOVE LOVED LOVELY LOVER LOVERS LOVES '
    'LOVING HEART HEARTS KISS KISSED KISSES HUG HUGGED HUGS CUDDLE CUDDLES '
    'DARLING SWEET SWEETER SWEETEST HONEY DEAREST BELOVED TOGETHER FOREVER '
    'ALWAYS PROMISE PROMISED PROMISES TRUST TRUSTED TRUSTS FAITH LOYAL '
    'LOYALTY HONEST HONESTLY HONESTY KIND KINDER KINDEST KINDLY KINDNESS '
    'GENTLE GENTLY TENDER TENDERLY WARM WARMER WARMEST WARMLY WARMTH COZY '
    'SNUG COMFORT COMFORTS SAFE SAFER SAFEST SAFELY SAFETY PEACE PEACEFUL '
    'QUIET QUIETER QUIETEST QUIETLY STILL SOFT SOFTER SOFTEST SOFTLY SMOOTH '
    'EASY EASIER EASIEST EASILY SIMPLE SIMPLER SIMPLEST SIMPLY HAPPY '
    'HAPPIER HAPPIEST HAPPILY HAPPINESS JOY JOYFUL JOYS GLAD GLADLY CHEER '
    'CHEERS CHEERFUL MERRY MERRILY LAUGH LAUGHS LAUGHED LAUGHING LAUGHTER '
    'SMILE SMILES SMILED SMILING GRIN GRINS GIGGLE GIGGLES FUN FUNNY PLAY '
    'PLAYS PLAYED PLAYING PLAYER PLAYERS GAME GAMES TOY TOYS DANCE DANCES '
    'DANCED DANCING DANCER DANCERS SING SINGS SANG SUNG SINGING SINGER '
    'SONG SONGS MUSIC MUSICAL MELODY MELODIES HARMONY RHYTHM BEAT BEATS '
    'DRUM DRUMS GUITAR GUITARS PIANO PIANOS VIOLIN VIOLINS TRUMPET FLUTE '
    'FLUTES HARP HARPS CELLO BANJO '
    // Nature, food, school, travel: universal words only.
    'SUN SUNS SUNNY SUNLIGHT SUNRISE SUNSET SUNSHINE MOON MOONS MOONLIGHT '
    'STAR STARS STARRY SKY SKIES CLOUD CLOUDS CLOUDY RAIN RAINS RAINED '
    'RAINING RAINY RAINBOW RAINBOWS SNOW SNOWS SNOWED SNOWING SNOWY '
    'SNOWBALL SNOWFLAKE SNOWMAN WIND WINDS WINDY WINDOW WINDOWS STORM '
    'STORMS STORMY THUNDER LIGHTNING RIVER RIVERS LAKE LAKES OCEAN OCEANS '
    'SEA SEAS SEASIDE SEASHELL BEACH BEACHES SAND SANDS SANDY ISLAND '
    'ISLANDS MOUNTAIN MOUNTAINS HILL HILLS HILLY VALLEY VALLEYS FOREST '
    'FORESTS TREE TREES LEAF LEAVES FLOWER FLOWERS GARDEN GARDENS GRASS '
    'FIELD FIELDS MEADOW MEADOWS DESERT DESERTS JUNGLE JUNGLES VOLCANO '
    'EARTHQUAKE HURRICANE TORNADO BREAD BREADS BUTTER BUTTERS CHEESE MILK '
    'MILKS EGG EGGS RICE PASTA PIZZA BURGER BURGERS SANDWICH SANDWICHES '
    'SALAD SALADS SOUP SOUPS FRUIT FRUITS APPLE APPLES BANANA BANANAS '
    'ORANGE ORANGES GRAPE GRAPES LEMON LEMONS MANGO MANGOES PEACH PEACHES '
    'PEAR PEARS MELON MELONS BERRY BERRIES CHERRY CHERRIES PLUM PLUMS FIG '
    'FIGS DATE DATES OLIVE OLIVES ONION ONIONS GARLIC POTATO POTATOES '
    'TOMATO TOMATOES CARROT CARROTS PEPPER PEPPERS SALT SUGAR HONEY FLOUR '
    'OIL OILS VINEGAR HERB HERBS SPICE SPICES TEA TEAS COFFEE COFFEES '
    'JUICE JUICES WATER WATERS SCHOOL SCHOOLS BOOK BOOKS BOOKED PENCIL '
    'PENCILS PEN PENS PAPER PAPERS DESK DESKS CHAIR CHAIRS TEACHER '
    'TEACHERS STUDENT STUDENTS LESSON LESSONS CLASS CLASSES EXAM EXAMS '
    'TEST TESTS QUIZ QUIZZES HOMEWORK STUDY STUDIES STUDIED STUDYING READ '
    'READS READING WRITE WRITES WROTE WRITTEN WRITING LEARN LEARNS LEARNED '
    'LEARNING TEACH TEACHES TAUGHT TEACHING TRAVEL TRAVELS TRAVELED '
    'TRAVELING TRAIN TRAINS PLANE PLANES BOAT BOATS SHIP SHIPS CAR CARS '
    'BUS BUSES BIKE BIKES WALK WALKS WALKED WALKING RUN RUNS RAN RUNNING '
    'JUMP JUMPS JUMPED JUMPING SWIM SWIMS SWAM SWIMMING CLIMB CLIMBS '
    'CLIMBED CLIMBING ROAD ROADS STREET STREETS BRIDGE BRIDGES TOWN TOWNS '
    'CITY CITIES VILLAGE VILLAGES MARKET MARKETS SHOP SHOPS STORE STORES '
    'BAKERY BAKERIES FARM FARMS FARMER FARMERS FIELD FIELDS BARN BARNS '
    'HORSE HORSES COW COWS GOAT GOATS SHEEP LAMB LAMBS PIG PIGS CHICKEN '
    'CHICKENS DUCK DUCKS DOG DOGS CAT CATS BIRD BIRDS FISH FISHES FROG '
    'FROGS SNAKE SNAKES LION LIONS TIGER TIGERS BEAR BEARS WOLF WOLVES '
    'FOX FOXES DEER RABBIT RABBITS MOUSE MICE RAT RATS BAT BATS BEE BEES '
    'ANT ANTS BUTTERFLY BUTTERFLIES SPIDER SPIDERS WORM WORMS SNAIL SNAILS '
    'TURTLE TURTLES SHARK SHARKS WHALE WHALES DOLPHIN DOLPHINS PENGUIN '
    'PENGUINS OWL OWLS EAGLE EAGLES HAWK HAWKS CROW CROWS ROBIN ROBINS '
    'SPARROW SPARROWS PIGEON PIGEONS GOOSE GEESE SWAN SWANS PEACOCK '
    'PEACOCKS MONKEY MONKEYS ELEPHANT ELEPHANTS GIRAFFE GIRAFFES ZEBRA '
    'ZEBRAS HIPPO HIPPOS RHINO RHINOS CROCODILE CROCODILES KANGAROO '
    'KANGAROOS KOALA KOALAS PANDA PANDAS POLAR GRIZZLY BROWN BLACK WHITE '
    'RED ORANGE YELLOW GREEN BLUE PURPLE PINK GRAY GREY GOLD GOLDEN '
    'SILVER BRONZE COPPER IRON STEEL WOOD WOODEN STONE STONES GLASS '
    'PLASTIC PAPER LEATHER COTTON WOOL SILK LINEN VELVET DENIM CANVAS '
    'MONDAY TUESDAY WEDNESDAY THURSDAY FRIDAY SATURDAY SUNDAY JANUARY '
    'FEBRUARY MARCH APRIL MAY JUNE JULY AUGUST SEPTEMBER OCTOBER NOVEMBER '
    'DECEMBER MORNING MORNINGS AFTERNOON AFTERNOONS EVENING EVENINGS NIGHT '
    'NIGHTS MIDNIGHT NOON TODAY TOMORROW YESTERDAY WEEK WEEKS MONTH MONTHS '
    'YEAR YEARS HOUR HOURS MINUTE MINUTES SECOND SECONDS MOMENT MOMENTS '
    'TIME TIMES CLOCK CLOCKS WATCH WATCHES CALENDAR CALENDARS SEASON '
    'SEASONS SPRING SUMMER AUTUMN WINTER BIRTHDAY BIRTHDAYS HOLIDAY '
    'HOLIDAYS VACATION VACATIONS JOURNEY JOURNEYS ADVENTURE ADVENTURES '
    'STORY STORIES TALE TALES POEM POEMS POET POETS POETRY NOVEL NOVELS '
    'LETTER LETTERS MESSAGE MESSAGES NOTE NOTES CARD CARDS GIFT GIFTS '
    'PRESENT PRESENTS FLOWER FLOWERS CANDLE CANDLES BALLOON BALLOONS CAKE '
    'CAKES PARTY PARTIES PICNIC PICNICS CAMP CAMPS CAMPFIRE CAMPFIRES TENT '
    'TENTS CABIN CABINS COTTAGE COTTAGES CASTLE CASTLES TOWER TOWERS PALACE '
    'PALACES TEMPLE TEMPLES CHURCH CHURCHES MOSQUE MOSQUES SYNAGOGUE '
    'SYNAGOGUES LIBRARY LIBRARIES MUSEUM MUSEUMS THEATRE THEATRES THEATER '
    'THEATERS CINEMA CINEMAS CONCERT CONCERTS FESTIVAL FESTIVALS PARADE '
    'PARADES CIRCUS CIRCUSES ZOO ZOOS AQUARIUM AQUARIUMS PARK PARKS '
    'PLAYGROUND PLAYGROUNDS GARDEN GARDENS ORCHARD ORCHARDS VINEYARD '
    'VINEYARDS MEADOW MEADOWS PASTURE PASTURES PRAIRIE PRAIRIES SAVANNA '
    'SAVANNAS TUNDRA GLACIER GLACIERS ICEBERG ICEBERGS WATERFALL '
    'WATERFALLS STREAM STREAMS POND PONDS POOL POOLS SPRING SPRINGS WELL '
    'WELLS FOUNTAIN FOUNTAINS HARBOR HARBORS HARBOUR HARBOURS PORT PORTS '
    'DOCK DOCKS PIER PIERS LIGHTHOUSE LIGHTHOUSES SAIL SAILS SAILED SAILING '
    'SAILOR SAILORS CAPTAIN CAPTAINS ANCHOR ANCHORS COMPASS COMPASSES MAP '
    'MAPS GLOBE GLOBES ATLAS ATLASES';

class CrushwordsPage extends StatefulWidget {
  const CrushwordsPage({super.key, this.link});

  /// Non-null when the board is played from two phones.
  final GameLink? link;

  @override
  State<CrushwordsPage> createState() => _CrushwordsState();
}

class _CrushwordsState extends State<CrushwordsPage> {
  static const _size = 11;
  static const _center = 5 * _size + 5;
  static const _kind = 'crushwords';
  static const _values = <String, int>{
    'A': 1,
    'B': 3,
    'C': 3,
    'D': 2,
    'E': 1,
    'F': 4,
    'G': 2,
    'H': 4,
    'I': 1,
    'J': 8,
    'K': 5,
    'L': 1,
    'M': 3,
    'N': 1,
    'O': 1,
    'P': 3,
    'Q': 10,
    'R': 1,
    'S': 1,
    'T': 1,
    'U': 1,
    'V': 4,
    'W': 4,
    'X': 8,
    'Y': 4,
    'Z': 10,
  };
  // Standard tile counts, blanks left out: a blank needs a letter picker
  // and the small word list makes blanks less useful than they look.
  static const _counts = <String, int>{
    'A': 9,
    'B': 2,
    'C': 2,
    'D': 4,
    'E': 12,
    'F': 2,
    'G': 3,
    'H': 2,
    'I': 9,
    'J': 1,
    'K': 1,
    'L': 4,
    'M': 2,
    'N': 6,
    'O': 8,
    'P': 2,
    'Q': 1,
    'R': 6,
    'S': 4,
    'T': 6,
    'U': 4,
    'V': 2,
    'W': 2,
    'X': 1,
    'Y': 2,
    'Z': 1,
  };

  final _random = math.Random();
  List<String?> _board = List.filled(_size * _size, null);
  List<String> _bag = [];
  List<List<String>> _racks = [[], []];
  final Map<int, int> _pending = {}; // cell -> rack index
  final List<int> _scores = [0, 0];
  final List<String> _recent = [];
  int _turn = 0;
  int _starter = 0;
  int? _selected;
  int _scoreless = 0;
  int? _winner;
  bool _draw = false;
  String? _note;
  GameLink? _link;

  bool get _over => _winner != null || _draw;
  bool get _boardEmpty => _board.every((cell) => cell == null);

  @override
  void initState() {
    super.initState();
    _deal();
    _link = widget.link;
    _bind();
  }

  @override
  void didUpdateWidget(CrushwordsPage old) {
    super.didUpdateWidget(old);
    if (old.link != widget.link) {
      _link?.removeListener(_onLink);
      _link = widget.link;
      _bind();
    }
  }

  @override
  void dispose() {
    _link?.removeListener(_onLink);
    _link?.close();
    super.dispose();
  }

  void _bind() {
    final link = _link;
    if (link == null) return;
    _load();
    link.addListener(_onLink);
  }

  void _onLink() {
    if (!mounted) return;
    setState(_load);
  }

  // --- linked game: the server's state, the host's 0 ---

  Map<String, dynamic> _wire() {
    final flip = _link != null && !_link!.isHost;
    int f(int p) => flip ? 1 - p : p;
    return {
      'board': [..._board],
      'bag': [..._bag],
      'racks': [for (final i in [0, 1]) [..._racks[f(i)]]],
      'scores': [for (final i in [0, 1]) _scores[f(i)]],
      'turn': f(_turn),
      'starter': f(_starter),
      'winner': _winner == null ? null : f(_winner!),
      'draw': _draw,
      'scoreless': _scoreless,
    };
  }

  /// Redraws from the server's state, in this phone's colours.
  void _load() {
    final link = _link;
    if (link == null) return;
    final flip = !link.isHost;
    int f(int p) => flip ? 1 - p : p;
    final s = link.state;
    final rawBoard = (s['board'] as List?) ?? const [];
    final board = List<String?>.filled(_size * _size, null);
    for (var i = 0; i < board.length && i < rawBoard.length; i++) {
      final v = rawBoard[i];
      if (v is String) board[i] = v;
    }
    _board = board;
    _bag = [
      for (final v in (s['bag'] as List?) ?? const [])
        if (v is String) v,
    ];
    final rawRacks = (s['racks'] as List?) ?? const [];
    List<String> rack(int i) {
      final src = i < rawRacks.length ? rawRacks[i] : null;
      return [
        for (final v in (src is List ? src : const []))
          if (v is String) v,
      ];
    }
    _racks = [rack(f(0)), rack(f(1))];
    final rawScores = (s['scores'] as List?) ?? const [];
    int score(int i) =>
        i < rawScores.length ? (rawScores[i] as num?)?.toInt() ?? 0 : 0;
    _scores[0] = score(f(0));
    _scores[1] = score(f(1));
    _turn = f((s['turn'] as num?)?.toInt() ?? 0);
    _starter = f((s['starter'] as num?)?.toInt() ?? 0);
    _winner = (s['winner'] as num?) == null
        ? null
        : f((s['winner'] as num).toInt());
    _draw = s['draw'] as bool? ?? false;
    _scoreless = (s['scoreless'] as num?)?.toInt() ?? 0;
    _pending.clear();
    _selected = null;
    _note = null;
    // A resignation ends the game with no winner in the state.
    if (link.status == 'finished' && _winner == null) {
      if (link.isDraw) {
        _draw = true;
      } else {
        _winner = link.iWon ? 0 : 1;
      }
    }
  }

  /// A fresh board from the same two phones; the host always starts.
  void _fresh() {
    _starter = 0;
    _deal();
  }

  void _reset() {
    final link = _link;
    if (link == null) {
      setState(() {
        _starter = 1 - _starter;
        _deal();
        _recent.add('New board. ${gamePlayerName(_starter)} starts.');
      });
      return;
    }
    if (link.active || link.invited) return;
    unawaited(_rematch());
  }

  /// A rematch is a fresh invite from two phones, so the partner accepts it
  /// from Games; this board leaves rather than sit on a dead board.
  Future<void> _rematch() async {
    final link = _link;
    if (link == null) return;
    _fresh();
    try {
      await link.rematch(_wire());
      if (mounted) Navigator.of(context).maybePop();
    } on ApiException catch (e) {
      _say(e.message);
    }
  }

  /// Hosts a fresh board with the partner (the menu's Play from two phones).
  Future<void> _startLinked() async {
    if (_link != null) return;
    _fresh();
    try {
      final created = await GameLink.host(_kind, _wire());
      if (!mounted) {
        created.close();
        return;
      }
      setState(() {
        _link = created;
        _bind();
      });
    } on ApiException catch (e) {
      _say(e.message);
    }
  }

  void _say(String message) {
    if (mounted) showToast(context, message);
  }

  /// Sends the turn. The winner can be either phone, so it is named from
  /// this phone's view instead of assuming the mover won.
  void _dispatch(String text) {
    final link = _link;
    if (link == null || text.isEmpty) return;
    final wire = _wire();
    if (_winner != null) {
      unawaited(link.finish(_winner == 0 ? 'me' : 'partner', wire));
    } else if (_draw) {
      unawaited(link.finish('draw', wire));
    } else {
      unawaited(link.move(text, wire));
    }
  }

  void _deal() {
    _board = List.filled(_size * _size, null);
    _bag = [
      for (final entry in _counts.entries)
        for (var i = 0; i < entry.value; i++) entry.key,
    ]..shuffle(_random);
    _racks = [_drawTiles(7), _drawTiles(7)];
    _pending.clear();
    _scores[0] = 0;
    _scores[1] = 0;
    _selected = null;
    _scoreless = 0;
    _winner = null;
    _draw = false;
    _note = null;
    _turn = _starter;
  }

  List<String> _drawTiles(int count) {
    final drawn = _bag.take(count).toList();
    _bag = _bag.skip(count).toList();
    return drawn;
  }

  void _refill(int player) {
    final needed = 7 - _racks[player].length;
    if (needed > 0) _racks[player].addAll(_drawTiles(needed));
  }

  /// Premium squares, mirrored so the board is fair from both ends.
  /// 3 = triple word, 2 = double word, TL/DL handled by letter factor.
  (int, int, String?) _premium(int row, int col) {
    bool near(List<(int, int)> bases) {
      for (final (r, c) in bases) {
        for (final (rr, cc) in [
          (r, c),
          (r, _size - 1 - c),
          (_size - 1 - r, c),
          (_size - 1 - r, _size - 1 - c),
          (c, r),
          (c, _size - 1 - r),
          (_size - 1 - c, r),
          (_size - 1 - c, _size - 1 - r),
        ]) {
          if (rr == row && cc == col) return true;
        }
      }
      return false;
    }

    if (near([(0, 0), (0, 5)])) return (1, 3, 'TW');
    if (row == 5 && col == 5) return (1, 2, '★');
    if (near([(1, 1), (2, 2), (3, 3), (4, 4)])) return (1, 2, 'DW');
    if (near([(1, 5), (2, 6)])) return (3, 1, 'TL');
    if (near([(0, 3), (4, 0), (1, 3)])) return (2, 1, 'DL');
    return (1, 1, null);
  }

  String? _letterAt(int cell) {
    final rackIndex = _pending[cell];
    if (rackIndex != null) return _racks[_turn][rackIndex];
    return _board[cell];
  }

  void _tapCell(int cell) {
    if (_over) return;
    if (_link != null && !_link!.myTurn) return;
    setState(() {
      _note = null;
      if (_pending.containsKey(cell)) {
        _selected = _pending.remove(cell);
        return;
      }
      if (_board[cell] != null) return;
      final selected = _selected;
      if (selected == null || _pending.values.contains(selected)) return;
      _pending[cell] = selected;
      _selected = null;
    });
  }

  void _tapRack(int index) {
    if (_over || _pending.values.contains(index)) return;
    if (_link != null && !_link!.myTurn) return;
    setState(() {
      _note = null;
      _selected = _selected == index ? null : index;
    });
  }

  /// Validates the pending tiles. Returns (score, main word) or sets
  /// [_note] and returns null.
  (int, String)? _evaluate() {
    if (_pending.isEmpty) {
      _note = 'Pick a tile, then tap a square to place it.';
      return null;
    }
    final cells = _pending.keys.toList()..sort();
    final rows = {for (final cell in cells) cell ~/ _size};
    final cols = {for (final cell in cells) cell % _size};
    if (rows.length > 1 && cols.length > 1) {
      _note = 'Tiles must sit in one row or one column.';
      return null;
    }
    // One tile: play along whichever neighbour it touches.
    final horizontal =
        rows.length == 1 &&
        (cells.length > 1 ||
            _touches(cells.first, 0, -1) ||
            _touches(cells.first, 0, 1) ||
            (!_touches(cells.first, -1, 0) && !_touches(cells.first, 1, 0)));
    final dr = horizontal ? 0 : 1;
    final dc = horizontal ? 1 : 0;

    List<int> lineThrough(int cell, int dr, int dc) {
      final line = [cell];
      for (final sign in [1, -1]) {
        var r = cell ~/ _size + dr * sign;
        var c = cell % _size + dc * sign;
        while (r >= 0 &&
            r < _size &&
            c >= 0 &&
            c < _size &&
            _letterAt(r * _size + c) != null) {
          line.add(r * _size + c);
          r += dr * sign;
          c += dc * sign;
        }
      }
      return line..sort();
    }

    final mainLine = lineThrough(cells.first, dr, dc);
    // Every square between the first and last pending tile must be filled.
    final span = horizontal
        ? [
            for (var c = cols.reduce(math.min); c <= cols.reduce(math.max); c++)
              rows.first * _size + c,
          ]
        : [
            for (var r = rows.reduce(math.min); r <= rows.reduce(math.max); r++)
              r * _size + cols.first,
          ];
    if (span.any((cell) => _letterAt(cell) == null)) {
      _note = 'No gaps. Fill every square between your tiles.';
      return null;
    }
    if (_boardEmpty) {
      if (!_pending.containsKey(_center)) {
        _note = 'First word must cover the centre star.';
        return null;
      }
    } else {
      final touchesBoard = cells.any(
        (cell) =>
            _board[cell] != null ||
            _touches(cell, 0, 1) ||
            _touches(cell, 0, -1) ||
            _touches(cell, 1, 0) ||
            _touches(cell, -1, 0),
      );
      if (!touchesBoard) {
        _note = 'Build off a letter already on the board.';
        return null;
      }
    }

    final words = <List<int>>[mainLine];
    for (final cell in cells) {
      final cross = lineThrough(cell, dc, dr);
      if (cross.length > 1) words.add(cross);
    }
    for (final word in words) {
      final text = [for (final cell in word) _letterAt(cell)!].join();
      if (text.length < 2) {
        _note = 'That makes a one-letter word. Extend it.';
        return null;
      }
      if (!_crushWords.contains(text)) {
        _note = '$text is not in the small word list yet.';
        return null;
      }
    }

    var score = 0;
    for (final word in words) {
      var wordScore = 0;
      var wordFactor = 1;
      for (final cell in word) {
        final letter = _letterAt(cell)!;
        var value = _values[letter]!;
        if (_pending.containsKey(cell)) {
          final (letterFactor, factor, _) = _premium(
            cell ~/ _size,
            cell % _size,
          );
          value *= letterFactor;
          wordFactor *= factor;
        }
        wordScore += value;
      }
      score += wordScore * wordFactor;
    }
    if (_pending.length == 7) score += 50; // all seven tiles, bingo
    final mainWord = [for (final cell in mainLine) _letterAt(cell)!].join();
    return (score, mainWord);
  }

  bool _touches(int cell, int dr, int dc) {
    final r = cell ~/ _size + dr;
    final c = cell % _size + dc;
    if (r < 0 || r >= _size || c < 0 || c >= _size) return false;
    return _board[r * _size + c] != null;
  }

  void _playWord() {
    final link = _link;
    if (_over) return;
    if (link != null && !link.myTurn) return;
    final result = _evaluate();
    var text = '';
    setState(() {
      if (result == null) return;
      final (score, word) = result;
      for (final entry in _pending.entries) {
        _board[entry.key] = _racks[_turn][entry.value];
      }
      final used = _pending.values.toList()..sort((a, b) => b - a);
      for (final index in used) {
        _racks[_turn].removeAt(index);
      }
      _pending.clear();
      _selected = null;
      _scores[_turn] += score;
      _scoreless = 0;
      text = '${gamePlayerName(_turn)} played $word for $score.';
      _recent.add(text);
      _note = null;
      if (_bag.isEmpty && _racks[_turn].isEmpty) {
        _finishByScore();
        return;
      }
      _refill(_turn);
      _turn = 1 - _turn;
    });
    _dispatch(text);
  }

  void _finishByScore() {
    if (_scores[0] == _scores[1]) {
      _draw = true;
      _recent.add('Level scores. A draw.');
    } else {
      _winner = _scores[0] > _scores[1] ? 0 : 1;
      _recent.add(
        '${gamePlayerName(_winner!)} takes it ${_scores[_winner!]} to '
        '${_scores[1 - _winner!]}.',
      );
    }
  }

  void _endTurnScoreless(String recent) {
    _pending.clear();
    _selected = null;
    _recent.add(recent);
    _scoreless++;
    if (_scoreless >= 6) {
      _finishByScore();
    } else {
      _turn = 1 - _turn;
    }
  }

  void _swap() {
    final link = _link;
    if (_over) return;
    if (link != null && !link.myTurn) return;
    var text = '';
    setState(() {
      final selected = _selected;
      if (selected == null) {
        _note = 'Pick the tile you want to swap first. It costs your turn.';
        return;
      }
      if (_bag.isEmpty) {
        _note = 'No tiles left in the bag to swap with.';
        return;
      }
      final old = _racks[_turn][selected];
      _racks[_turn][selected] = _drawTiles(1).first;
      _bag.add(old);
      _bag.shuffle(_random);
      _note = null;
      text = '${gamePlayerName(_turn)} swapped a tile.';
      _endTurnScoreless(text);
    });
    _dispatch(text);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    // Two phones each show their own rack; the partner's stays hidden.
    final rack = _link != null ? _racks[0] : _racks[_turn];
    return GameShell(
      title: 'Crushwords',
      subtitle: 'Versus. Build words off each other\'s letters.',
      howToPlay:
          'Pick a tile from your rack, tap a square to place it, then '
          'play the word. The first word covers the centre star, later '
          'words build off letters already down, and every word you '
          'make across counts too. Premium squares only count the turn '
          'a tile lands on them. Using all seven tiles scores 50 extra. '
          'The word list is small and bundled, so an uncommon word may '
          'be refused. Hand the phone over after your turn.',
      recentTurns: _link?.recent ?? _recent,
      scores: [
        (Couple.selfName, '${_scores[0]}'),
        (Couple.partnerName, '${_scores[1]}'),
        ('Tiles left', '${_bag.length}'),
      ],
      bannerPlayer: _winner ?? _turn,
      bannerText: _draw
          ? 'Level at ${_scores[0]}. Nobody blinked.'
          : _winner != null
          ? '${gamePlayerName(_winner!)} wins ${_scores[_winner!]} to '
                '${_scores[1 - _winner!]}.'
          : _note ??
                (_link != null && _turn == 1
                    ? '${Couple.partnerName} is playing.'
                    : _pending.isEmpty
                    ? 'Your rack, ${gamePlayerName(_turn)}. '
                          '${_boardEmpty ? 'Cover the star.' : 'Build off the board.'}'
                    : '${_pending.length} tile${_pending.length == 1 ? '' : 's'} '
                          'down. Play it or tap a tile to lift it.'),
      gameOver: _over,
      link: _link,
      onLink: api.configured && Couple.paired ? _startLinked : null,
      onPlayAgain: _reset,
      onPassTurn: () {
        if (_link != null) {
          return 'Turns follow the two phones. Play to hand it over.';
        }
        if (_over) return 'The board is finished. Play again to keep going.';
        setState(() => _endTurnScoreless('${gamePlayerName(_turn)} passed.'));
        return _over
            ? 'Six quiet turns. The board is settled.'
            : 'Turn passed to ${gamePlayerName(_turn)}.';
      },
      onResign: () {
        final link = _link;
        if (link != null) {
          if (!link.active) return 'Nothing to resign.';
          unawaited(link.resign());
          return 'Match resigned. ${Couple.partnerName} takes this one.';
        }
        if (_over) return 'The board is already finished.';
        setState(() {
          _winner = 1 - _turn;
          _pending.clear();
          _recent.add('${gamePlayerName(_turn)} resigned.');
        });
        return 'Match resigned. ${gamePlayerName(_winner!)} takes this one.';
      },
      board: Column(
        children: [
          Expanded(
            child: Center(
              child: AspectRatio(
                aspectRatio: 1,
                child: gamePanel(
                  context,
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final gap = 2.0;
                      final cell =
                          (constraints.maxWidth - gap * (_size - 1)) / _size;
                      return Column(
                        children: [
                          for (var row = 0; row < _size; row++) ...[
                            if (row > 0) SizedBox(height: gap),
                            Row(
                              children: [
                                for (var col = 0; col < _size; col++) ...[
                                  if (col > 0) SizedBox(width: gap),
                                  _cell(context, row * _size + col, cell),
                                ],
                              ],
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              for (var i = 0; i < 7; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: i < rack.length
                      ? _rackTile(context, i, rack[i])
                      : const SizedBox(height: 52),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: GameButton(
                  label: 'Clear',
                  onTap: _pending.isEmpty
                      ? null
                      : () => setState(() {
                          _pending.clear();
                          _selected = null;
                          _note = null;
                        }),
                  primary: false,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GameButton(label: 'Swap', onTap: _swap, primary: false),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: GameButton(
                  label: 'Play word',
                  onTap: _playWord,
                  primary: true,
                ),
              ),
            ],
          ),
          if (_note != null) ...[
            const SizedBox(height: 8),
            Text(
              _note!,
              textAlign: TextAlign.center,
              style: Nest.ui(
                13,
                17,
                FontWeight.w600,
                color: colors.mutedForeground,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _cell(BuildContext context, int index, double size) {
    final colors = context.theme.colors;
    final letter = _letterAt(index);
    final pending = _pending.containsKey(index);
    final (_, _, label) = _premium(index ~/ _size, index % _size);
    final Color bg;
    final Color fg;
    if (pending) {
      bg = gamePlayerColor(context, _turn);
      fg = _turn == 0 ? Nest.n0 : Nest.n900;
    } else if (letter != null) {
      bg = colors.foreground;
      fg = colors.background;
    } else if (label == 'TW') {
      bg = Nest.n900;
      fg = Nest.n0;
    } else if (label == 'DW' || label == '★') {
      bg = Nest.partnerB(context).withValues(alpha: 0.22);
      fg = Nest.partnerBText(context);
    } else if (label == 'TL') {
      bg = Nest.partnerA(context).withValues(alpha: 0.18);
      fg = Nest.partnerAText(context);
    } else if (label == 'DL') {
      bg = colors.background;
      fg = colors.mutedForeground;
    } else {
      bg = colors.background;
      fg = colors.mutedForeground;
    }
    return GestureDetector(
      onTap: () => _tapCell(index),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(5),
          border: label == 'DL' && letter == null
              ? Border.all(color: colors.border)
              : null,
        ),
        alignment: Alignment.center,
        child: letter != null
            ? Stack(
                children: [
                  Center(
                    child: Text(
                      letter,
                      style: Nest.display(
                        size * 0.52,
                        size * 0.6,
                        FontWeight.w800,
                        color: fg,
                      ),
                    ),
                  ),
                  Positioned(
                    top: 1,
                    right: 2,
                    child: Text(
                      '${_values[letter]}',
                      style: Nest.ui(7, 8, FontWeight.w700, color: fg),
                    ),
                  ),
                ],
              )
            : label == null
            ? null
            : Text(label, style: Nest.ui(8, 9, FontWeight.w700, color: fg)),
      ),
    );
  }

  Widget _rackTile(BuildContext context, int index, String letter) {
    final colors = context.theme.colors;
    final used = _pending.values.contains(index);
    final selected = _selected == index;
    return GestureDetector(
      onTap: () => _tapRack(index),
      child: Opacity(
        opacity: used ? 0.25 : 1,
        child: Container(
          height: 52,
          decoration: BoxDecoration(
            color: selected
                ? gamePlayerColor(context, _turn)
                : colors.background,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? gamePlayerColor(context, _turn) : colors.border,
              width: selected ? 2 : 1,
            ),
          ),
          child: Stack(
            children: [
              Center(
                child: Text(
                  letter,
                  style: Nest.display(
                    24,
                    28,
                    FontWeight.w800,
                    color: selected
                        ? (_turn == 0 ? Nest.n0 : Nest.n900)
                        : colors.foreground,
                  ),
                ),
              ),
              Positioned(
                top: 4,
                right: 6,
                child: Text(
                  '${_values[letter]}',
                  style: Nest.ui(
                    10,
                    12,
                    FontWeight.w700,
                    color: selected
                        ? (_turn == 0 ? Nest.n0 : Nest.n900)
                        : colors.mutedForeground,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
