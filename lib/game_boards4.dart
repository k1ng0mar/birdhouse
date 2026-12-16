import 'dart:async';
import 'dart:math' as math;

import 'package:chessground/chessground.dart' as cg;
import 'package:dartchess/dartchess.dart' as dc;
import 'package:flutter/scheduler.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import 'game_boards.dart';
import 'session.dart';
import 'theme.dart';

/// Game boards batch 4: Crushwords, Sling Puck, Table Tennis, Chess.
/// Approved boards: games.html (crushwords / sling-puck / table-tennis /
/// chess sections), DIRECTION.md. Same GameShell, standard menu (How to
/// play, Mute sounds, Recent turns, Pass turn, Resign match, no send
/// feedback) and score cards as batches 1-2, no nav bar inside a game.
/// shortcut: local play on one device (pass-and-play for turn games,
/// two hands for the live ones), wire each board to the Rust realtime
/// backend when it lands so partners play from their own phones. No fake
/// live partner anywhere here: the top side is the partner's hands on
/// this same screen until sync exists.

String _name(int player) => gamePlayerName(player);

Widget _actionButton(
  BuildContext context,
  String label,
  VoidCallback? onTap, {
  bool primary = false,
}) {
  final colors = context.theme.colors;
  return Semantics(
    button: true,
    label: label,
    child: GestureDetector(
      onTap: onTap,
      child: Container(
        height: 50,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: primary ? colors.foreground : colors.muted,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: Nest.ui(
            15,
            19,
            FontWeight.w700,
            color: primary ? colors.background : colors.foreground,
          ),
        ),
      ),
    ),
  );
}

/// Small black chip naming who owns which end of a live board.
Widget _endLabel(String text) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: Nest.n900,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(text, style: Nest.ui(12, 15, FontWeight.w700, color: Nest.n0)),
  );
}

// ---------------------------------------------------------------------------
// Crushwords, Scrabble-style versus board
// ---------------------------------------------------------------------------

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
  const CrushwordsPage({super.key});

  @override
  State<CrushwordsPage> createState() => _CrushwordsState();
}

class _CrushwordsState extends State<CrushwordsPage> {
  static const _size = 11;
  static const _center = 5 * _size + 5;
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

  bool get _over => _winner != null || _draw;
  bool get _boardEmpty => _board.every((cell) => cell == null);

  @override
  void initState() {
    super.initState();
    _deal();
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
    if (_over) return;
    final result = _evaluate();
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
      _recent.add('${_name(_turn)} played $word for $score.');
      _note = null;
      if (_bag.isEmpty && _racks[_turn].isEmpty) {
        _finishByScore();
        return;
      }
      _refill(_turn);
      _turn = 1 - _turn;
    });
  }

  void _finishByScore() {
    if (_scores[0] == _scores[1]) {
      _draw = true;
      _recent.add('Level scores. A draw.');
    } else {
      _winner = _scores[0] > _scores[1] ? 0 : 1;
      _recent.add(
        '${_name(_winner!)} takes it ${_scores[_winner!]} to '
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
    if (_over) return;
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
      _endTurnScoreless('${_name(_turn)} swapped a tile.');
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final rack = _racks[_turn];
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
      recentTurns: _recent,
      scores: [
        (Couple.selfName, '${_scores[0]}'),
        (Couple.partnerName, '${_scores[1]}'),
        ('Tiles left', '${_bag.length}'),
      ],
      bannerPlayer: _winner ?? _turn,
      bannerText: _draw
          ? 'Level at ${_scores[0]}. Nobody blinked.'
          : _winner != null
          ? '${_name(_winner!)} wins ${_scores[_winner!]} to '
                '${_scores[1 - _winner!]}.'
          : _note ??
                (_pending.isEmpty
                    ? 'Your rack, ${_name(_turn)}. '
                          '${_boardEmpty ? 'Cover the star.' : 'Build off the board.'}'
                    : '${_pending.length} tile${_pending.length == 1 ? '' : 's'} '
                          'down. Play it or tap a tile to lift it.'),
      gameOver: _over,
      onPlayAgain: () => setState(() {
        _starter = 1 - _starter;
        _deal();
        _recent.add('New board. ${_name(_starter)} starts.');
      }),
      onPassTurn: () {
        if (_over) return 'The board is finished. Play again to keep going.';
        setState(() => _endTurnScoreless('${_name(_turn)} passed.'));
        return _over
            ? 'Six quiet turns. The board is settled.'
            : 'Turn passed to ${_name(_turn)}.';
      },
      onResign: () {
        if (_over) return 'The board is already finished.';
        setState(() {
          _winner = 1 - _turn;
          _pending.clear();
          _recent.add('${_name(_turn)} resigned.');
        });
        return 'Match resigned. ${_name(_winner!)} takes this one.';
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
                child: _actionButton(
                  context,
                  'Clear',
                  _pending.isEmpty
                      ? null
                      : () => setState(() {
                          _pending.clear();
                          _selected = null;
                          _note = null;
                        }),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: _actionButton(context, 'Swap', _swap)),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: _actionButton(
                  context,
                  'Play word',
                  _playWord,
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

// ---------------------------------------------------------------------------
// Sling Puck, live local
// ---------------------------------------------------------------------------

class _Puck {
  Offset pos; // normalised 0..1 across the board
  Offset vel; // normalised units per second
  final int owner;
  _Puck(this.pos, this.owner) : vel = Offset.zero;
}

class SlingPuckPage extends StatefulWidget {
  const SlingPuckPage({super.key});

  @override
  State<SlingPuckPage> createState() => _SlingPuckState();
}

class _SlingPuckState extends State<SlingPuckPage>
    with SingleTickerProviderStateMixin {
  static const _puckRadius = 18.0;
  static const _gapHalf = 40.0; // half the divider gap, px
  static const _roundsToWin = 3;

  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;
  Size _boardSize = Size.zero;
  List<_Puck> _pucks = [];
  // pointer id -> (puck, grab point px, current point px)
  final Map<int, (_Puck, Offset, Offset)> _grabs = {};
  final List<int> _rounds = [0, 0];
  final List<String> _recent = [];
  int? _winner;
  int? _roundWinner;
  Timer? _roundTimer;

  bool get _over => _winner != null;
  int get _bottomCount => _pucks.where((p) => p.pos.dy > 0.5).length;
  int get _topCount => _pucks.where((p) => p.pos.dy <= 0.5).length;

  @override
  void initState() {
    super.initState();
    _rack();
    _ticker = createTicker(_tick)..start();
  }

  @override
  void dispose() {
    _roundTimer?.cancel();
    _ticker.dispose();
    super.dispose();
  }

  void _rack() {
    _grabs.clear();
    _roundWinner = null;
    _pucks = [
      for (var i = 0; i < 5; i++) _Puck(Offset(0.18 + i * 0.16, 0.82), 0),
      for (var i = 0; i < 5; i++) _Puck(Offset(0.18 + i * 0.16, 0.18), 1),
    ];
  }

  void _tick(Duration elapsed) {
    final dt = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (dt <= 0 || dt > 0.05 || _boardSize == Size.zero) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    if (_over || _roundWinner != null) return;
    final moving = _pucks.any((p) => p.vel.distance > 0.001);
    if (!moving && _grabs.isEmpty) return;
    setState(() => _step(dt));
    _checkRound();
  }

  void _step(double dt) {
    final w = _boardSize.width;
    final h = _boardSize.height;
    final grabbed = {for (final grab in _grabs.values) grab.$1};
    for (final puck in _pucks) {
      if (grabbed.contains(puck)) continue;
      final prev = puck.pos;
      var pos = puck.pos + puck.vel * dt;
      var vel = puck.vel * math.pow(0.35, dt).toDouble(); // friction
      if (vel.distance < 0.01) vel = Offset.zero;
      // Walls.
      final rx = _puckRadius / w;
      final ry = _puckRadius / h;
      if (pos.dx < rx) {
        pos = Offset(rx, pos.dy);
        vel = Offset(-vel.dx * 0.82, vel.dy);
      } else if (pos.dx > 1 - rx) {
        pos = Offset(1 - rx, pos.dy);
        vel = Offset(-vel.dx * 0.82, vel.dy);
      }
      if (pos.dy < ry) {
        pos = Offset(pos.dx, ry);
        vel = Offset(vel.dx, -vel.dy * 0.82);
      } else if (pos.dy > 1 - ry) {
        pos = Offset(pos.dx, 1 - ry);
        vel = Offset(vel.dx, -vel.dy * 0.82);
      }
      // Divider: a bar across the middle with a gap in the centre. A
      // puck outside the gap bounces back to the side it came from.
      final midY = h / 2;
      final yPx = pos.dy * h;
      final xPx = pos.dx * w;
      if ((xPx - w / 2).abs() > _gapHalf &&
          (yPx - midY).abs() < _puckRadius + 3) {
        final fromBelow = prev.dy > 0.5;
        pos = Offset(
          pos.dx,
          (midY + (fromBelow ? _puckRadius + 3 : -_puckRadius - 3)) / h,
        );
        vel = Offset(vel.dx, -vel.dy * 0.82);
      }
      puck.pos = pos;
      puck.vel = vel;
    }
    // Puck against puck: equal mass, swap the velocity along the line
    // between centres. Good enough for wooden discs.
    for (var i = 0; i < _pucks.length; i++) {
      for (var j = i + 1; j < _pucks.length; j++) {
        final a = _pucks[i];
        final b = _pucks[j];
        final deltaPx = Offset(
          (b.pos.dx - a.pos.dx) * w,
          (b.pos.dy - a.pos.dy) * h,
        );
        final dist = deltaPx.distance;
        if (dist == 0 || dist >= _puckRadius * 2) continue;
        final normal = deltaPx / dist;
        final push = (_puckRadius * 2 - dist) / 2;
        if (!grabbed.contains(a)) {
          a.pos -= Offset(normal.dx * push / w, normal.dy * push / h);
        }
        if (!grabbed.contains(b)) {
          b.pos += Offset(normal.dx * push / w, normal.dy * push / h);
        }
        final aVelPx = Offset(a.vel.dx * w, a.vel.dy * h);
        final bVelPx = Offset(b.vel.dx * w, b.vel.dy * h);
        final along =
            (bVelPx - aVelPx).dx * normal.dx + (bVelPx - aVelPx).dy * normal.dy;
        if (along < 0) {
          final impulse = normal * along;
          if (!grabbed.contains(a)) {
            final v = aVelPx + impulse;
            a.vel = Offset(v.dx / w, v.dy / h);
          }
          if (!grabbed.contains(b)) {
            final v = bVelPx - impulse;
            b.vel = Offset(v.dx / w, v.dy / h);
          }
        }
      }
    }
  }

  void _checkRound() {
    if (_over || _roundWinner != null || _pucks.isEmpty) return;
    // A puck still in the gap has not cleared anything yet.
    if (_pucks.any((p) => (p.pos.dy - 0.5).abs() < 0.07)) return;
    // First to clear their own side takes the round.
    final winner = _bottomCount == 0
        ? 0
        : _topCount == 0
        ? 1
        : null;
    if (winner == null) return;
    setState(() {
      _roundWinner = winner;
      _rounds[winner]++;
      _recent.add(
        '${_name(winner)} cleared their side. '
        'Rounds ${_rounds[0]} to ${_rounds[1]}.',
      );
      if (_rounds[winner] >= _roundsToWin) _winner = winner;
    });
    if (!_over) {
      _roundTimer = Timer(const Duration(milliseconds: 1400), () {
        if (mounted) setState(_rack);
      });
    }
  }

  void _pointerDown(PointerDownEvent event) {
    if (_over || _roundWinner != null || _boardSize == Size.zero) return;
    final point = event.localPosition;
    _Puck? nearest;
    var best = 52.0;
    for (final puck in _pucks) {
      if (_grabs.values.any((grab) => grab.$1 == puck)) continue;
      // You sling from your own end: only pucks on your half.
      final puckPx = Offset(
        puck.pos.dx * _boardSize.width,
        puck.pos.dy * _boardSize.height,
      );
      final sameHalf =
          (point.dy > _boardSize.height / 2) ==
          (puckPx.dy > _boardSize.height / 2);
      if (!sameHalf) continue;
      final dist = (puckPx - point).distance;
      if (dist < best) {
        best = dist;
        nearest = puck;
      }
    }
    if (nearest == null) return;
    setState(() {
      nearest!.vel = Offset.zero;
      _grabs[event.pointer] = (nearest, point, point);
    });
  }

  void _pointerMove(PointerMoveEvent event) {
    final grab = _grabs[event.pointer];
    if (grab == null) return;
    setState(
      () => _grabs[event.pointer] = (grab.$1, grab.$2, event.localPosition),
    );
  }

  void _pointerUp(PointerEvent event) {
    final grab = _grabs.remove(event.pointer);
    if (grab == null) return;
    final (puck, start, current) = grab;
    // Pull back, release: launch opposite the pull.
    var launchPx = (start - current) * 6.5;
    if (launchPx.distance > 1500) {
      launchPx = launchPx / launchPx.distance * 1500;
    }
    setState(() {
      if (launchPx.distance > 60) {
        puck.vel = Offset(
          launchPx.dx / _boardSize.width,
          launchPx.dy / _boardSize.height,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return GameShell(
      title: 'Sling Puck',
      subtitle: 'Versus, live on this screen. First to clear their side.',
      howToPlay:
          'Both of you play at once, one at each end. Grab a puck on '
          'your half, pull back and release to sling it through the gap '
          'in the divider. First to get every puck off their side takes '
          'the round, first to $_roundsToWin rounds takes the match.',
      recentTurns: _recent,
      scores: [
        ('${Couple.selfName} rounds', '${_rounds[0]}'),
        ('${Couple.partnerName} rounds', '${_rounds[1]}'),
        ('On your side', '$_bottomCount'),
      ],
      bannerPlayer: _winner ?? _roundWinner ?? 0,
      bannerText: _winner != null
          ? '${_name(_winner!)} takes the match '
                '${_rounds[_winner!]} rounds to ${_rounds[1 - _winner!]}.'
          : _roundWinner != null
          ? '${_name(_roundWinner!)} cleared their side. Re-racking.'
          : 'Pull back and release to sling. '
                '${Couple.partnerName} plays from the top.',
      gameOver: _over,
      onPlayAgain: () => setState(() {
        _rounds[0] = 0;
        _rounds[1] = 0;
        _winner = null;
        _rack();
        _recent.add('New match. First to $_roundsToWin rounds.');
      }),
      onPassTurn: () {
        if (_over) return 'The match is finished. Play again to keep going.';
        // Live game, no turns: passing re-racks a stuck round instead.
        _roundTimer?.cancel();
        setState(_rack);
        return 'No turns here, it is live. Round re-racked.';
      },
      onResign: () {
        if (_over) return 'The match is already finished.';
        _roundTimer?.cancel();
        setState(() {
          _winner = 1;
          _recent.add('${Couple.selfName} resigned.');
        });
        return 'Match resigned. ${Couple.partnerName} takes this one.';
      },
      board: LayoutBuilder(
        builder: (context, constraints) {
          _boardSize = Size(constraints.maxWidth, constraints.maxHeight);
          return Listener(
            onPointerDown: _pointerDown,
            onPointerMove: _pointerMove,
            onPointerUp: _pointerUp,
            onPointerCancel: _pointerUp,
            child: Container(
              decoration: BoxDecoration(
                color: colors.background,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: colors.border, width: 2),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(26),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _SlingPainter(
                          pucks: _pucks,
                          grabs: _grabs.values.toList(),
                          radius: _puckRadius,
                          gapHalf: _gapHalf,
                          colorA: Nest.partnerA(context),
                          colorB: Nest.partnerB(context),
                          ink: colors.foreground,
                          faint: colors.border,
                        ),
                      ),
                    ),
                    Positioned(
                      top: 12,
                      left: 14,
                      child: _endLabel(Couple.partnerName),
                    ),
                    Positioned(
                      bottom: 12,
                      left: 14,
                      child: _endLabel(Couple.selfName),
                    ),
                    Positioned(top: 12, right: 14, child: _endLabel('LIVE')),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SlingPainter extends CustomPainter {
  final List<_Puck> pucks;
  final List<(_Puck, Offset, Offset)> grabs;
  final double radius;
  final double gapHalf;
  final Color colorA;
  final Color colorB;
  final Color ink;
  final Color faint;

  const _SlingPainter({
    required this.pucks,
    required this.grabs,
    required this.radius,
    required this.gapHalf,
    required this.colorA,
    required this.colorB,
    required this.ink,
    required this.faint,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final midY = size.height / 2;
    // Centre circle and divider with its gap.
    canvas.drawCircle(
      Offset(size.width / 2, midY),
      gapHalf,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = faint,
    );
    final bar = Paint()..color = ink;
    canvas.drawRect(
      Rect.fromLTWH(0, midY - 3, size.width / 2 - gapHalf, 6),
      bar,
    );
    canvas.drawRect(
      Rect.fromLTWH(
        size.width / 2 + gapHalf,
        midY - 3,
        size.width / 2 - gapHalf,
        6,
      ),
      bar,
    );
    // Aim lines for held pucks.
    for (final (puck, start, current) in grabs) {
      final centre = Offset(
        puck.pos.dx * size.width,
        puck.pos.dy * size.height,
      );
      final aim = centre + (start - current);
      canvas.drawLine(
        centre,
        aim,
        Paint()
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round
          ..color = (puck.owner == 0 ? colorA : colorB).withValues(alpha: 0.55),
      );
    }
    for (final puck in pucks) {
      final centre = Offset(
        puck.pos.dx * size.width,
        puck.pos.dy * size.height,
      );
      canvas.drawCircle(
        centre,
        radius,
        Paint()..color = puck.owner == 0 ? colorA : colorB,
      );
      canvas.drawCircle(
        centre,
        radius * 0.55,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..color = Nest.n0.withValues(alpha: 0.75),
      );
    }
  }

  @override
  bool shouldRepaint(_SlingPainter old) => true;
}

// ---------------------------------------------------------------------------
// Table Tennis, live local
// ---------------------------------------------------------------------------

class TableTennisPage extends StatefulWidget {
  const TableTennisPage({super.key});

  @override
  State<TableTennisPage> createState() => _TableTennisState();
}

class _TableTennisState extends State<TableTennisPage>
    with SingleTickerProviderStateMixin {
  static const _ballRadius = 11.0;
  static const _paddleWidth = 92.0;
  static const _paddleInset = 34.0; // paddle centre from each end, px

  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;
  Size _boardSize = Size.zero;
  final List<int> _points = [0, 0];
  final List<String> _recent = [];
  // Paddle centre x, normalised. Index 0 is the bottom player.
  final List<double> _paddles = [0.5, 0.5];
  final List<double> _paddleVel = [0, 0]; // px per second, for spin
  final Map<int, int> _pointerPaddle = {}; // pointer id -> player
  Offset _ball = const Offset(0.5, 0.85);
  Offset _ballVel = Offset.zero; // px per second
  bool _waiting = true; // between points, serve coming
  bool _serveFlip = false; // pass turn hands the serve over once
  int? _winner;
  Timer? _serveTimer;

  bool get _over => _winner != null;

  /// Serve swaps every two points, every point once both reach ten.
  int get _server {
    final total = _points[0] + _points[1];
    final base = (_points[0] >= 10 && _points[1] >= 10)
        ? total % 2
        : (total ~/ 2) % 2;
    return _serveFlip ? 1 - base : base;
  }

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick)..start();
    _queueServe();
  }

  @override
  void dispose() {
    _serveTimer?.cancel();
    _ticker.dispose();
    super.dispose();
  }

  void _queueServe() {
    _waiting = true;
    _ballVel = Offset.zero;
    _serveTimer?.cancel();
    _serveTimer = Timer(const Duration(milliseconds: 1100), _serve);
  }

  void _serve() {
    if (!mounted || _over || _boardSize == Size.zero) {
      // Board not laid out yet on the first serve: try again shortly.
      if (mounted && !_over) {
        _serveTimer = Timer(const Duration(milliseconds: 300), _serve);
      }
      return;
    }
    final server = _server;
    setState(() {
      _waiting = false;
      _ball = Offset(
        _paddles[server],
        server == 0
            ? 1 - (_paddleInset + 26) / _boardSize.height
            : (_paddleInset + 26) / _boardSize.height,
      );
      // Angle alternates with the score so serves do not repeat.
      final angle = ((_points[0] + _points[1]) % 3 - 1) * 90.0;
      _ballVel = Offset(angle, server == 0 ? -430 : 430);
    });
  }

  void _tick(Duration elapsed) {
    final dt = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (dt <= 0 || dt > 0.05 || _boardSize == Size.zero) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    if (_over) return;
    if (_waiting) {
      // Ball rests on the server's paddle while they line up.
      final server = _server;
      final resting = Offset(
        _paddles[server],
        server == 0
            ? 1 - (_paddleInset + 26) / _boardSize.height
            : (_paddleInset + 26) / _boardSize.height,
      );
      if (resting != _ball) setState(() => _ball = resting);
      return;
    }
    setState(() => _step(dt));
  }

  void _step(double dt) {
    final w = _boardSize.width;
    final h = _boardSize.height;
    var pos = Offset(
      _ball.dx + _ballVel.dx * dt / w,
      _ball.dy + _ballVel.dy * dt / h,
    );
    var vel = _ballVel;
    // Side walls bounce: arcade simplification, keeps rallies alive on a
    // phone-width table instead of ending on every wide ball.
    if (pos.dx * w < _ballRadius) {
      pos = Offset(_ballRadius / w, pos.dy);
      vel = Offset(-vel.dx, vel.dy);
    } else if (pos.dx * w > w - _ballRadius) {
      pos = Offset(1 - _ballRadius / w, pos.dy);
      vel = Offset(-vel.dx, vel.dy);
    }
    // Paddles.
    for (final player in [0, 1]) {
      final paddleY = player == 0 ? h - _paddleInset : _paddleInset;
      final movingToward = player == 0 ? vel.dy > 0 : vel.dy < 0;
      final crossed = player == 0
          ? _ball.dy * h < paddleY && pos.dy * h >= paddleY - _ballRadius
          : _ball.dy * h > paddleY && pos.dy * h <= paddleY + _ballRadius;
      if (!movingToward || !crossed) continue;
      final offsetPx = pos.dx * w - _paddles[player] * w;
      if (offsetPx.abs() > _paddleWidth / 2 + _ballRadius) continue;
      final speed = math.min(vel.dy.abs() * 1.06 + 24, 980.0);
      vel = Offset(
        (offsetPx / (_paddleWidth / 2) * 330 + _paddleVel[player] * 0.35).clamp(
          -560,
          560,
        ),
        player == 0 ? -speed : speed,
      );
      pos = Offset(
        pos.dx,
        (paddleY + (player == 0 ? -_ballRadius - 1 : _ballRadius + 1)) / h,
      );
    }
    _ball = pos;
    _ballVel = vel;
    if (pos.dy * h < -_ballRadius) {
      _point(0);
    } else if (pos.dy * h > h + _ballRadius) {
      _point(1);
    }
  }

  void _point(int scorer) {
    _points[scorer]++;
    _serveFlip = false;
    _recent.add(
      '${_name(scorer)} takes the point. ${_points[0]} to ${_points[1]}.',
    );
    final other = 1 - scorer;
    if (_points[scorer] >= 11 && _points[scorer] - _points[other] >= 2) {
      _winner = scorer;
      _recent.add('${_name(scorer)} wins the game.');
    } else {
      _queueServe();
    }
  }

  void _movePaddle(int player, double xPx, double dtSeconds) {
    final w = _boardSize.width;
    if (w == 0) return;
    final next = (xPx / w).clamp(
      _paddleWidth / 2 / w,
      1 - _paddleWidth / 2 / w,
    );
    if (dtSeconds > 0) {
      _paddleVel[player] = (next - _paddles[player]) * w / dtSeconds;
    }
    _paddles[player] = next;
  }

  void _pointerDown(PointerDownEvent event) {
    if (_over || _boardSize == Size.zero) return;
    final player = event.localPosition.dy > _boardSize.height / 2 ? 0 : 1;
    _pointerPaddle[event.pointer] = player;
    setState(() => _movePaddle(player, event.localPosition.dx, 0));
  }

  void _pointerMove(PointerMoveEvent event) {
    final player = _pointerPaddle[event.pointer];
    if (player == null) return;
    setState(
      // Pointer move cadence is roughly a frame; exact spin timing
      // does not need more precision than that.
      () => _movePaddle(player, event.localPosition.dx, 0.016),
    );
  }

  void _pointerUp(PointerEvent event) {
    final player = _pointerPaddle.remove(event.pointer);
    if (player != null) _paddleVel[player] = 0;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return GameShell(
      title: 'Table Tennis',
      subtitle: 'Versus, live on this screen. Fast hands, faster mouths.',
      howToPlay:
          'Both of you play at once, one paddle at each end. Drag on '
          'your half to move your paddle. Where the ball lands on the '
          'paddle sets its angle, and a moving paddle adds spin. Serve '
          'swaps every two points. First to 11, clear by two.',
      recentTurns: _recent,
      scores: [
        (Couple.selfName, '${_points[0]}'),
        (Couple.partnerName, '${_points[1]}'),
        ('Serve', _name(_server)),
      ],
      bannerPlayer: _winner ?? _server,
      bannerText: _winner != null
          ? '${_name(_winner!)} wins ${_points[_winner!]} to '
                '${_points[1 - _winner!]}.'
          : _waiting
          ? '${_name(_server)} serves. Drag your paddle, '
                '${_server == 0 ? Couple.partnerName : Couple.selfName}, get ready.'
          : 'Rally on. Do not let it past your end.',
      gameOver: _over,
      onPlayAgain: () => setState(() {
        _points[0] = 0;
        _points[1] = 0;
        _winner = null;
        _serveFlip = false;
        _recent.add('New game. First to 11.');
        _queueServe();
      }),
      onPassTurn: () {
        if (_over) return 'The game is finished. Play again to keep going.';
        if (!_waiting) return 'Mid-rally. Pass the serve between points.';
        setState(() => _serveFlip = !_serveFlip);
        return 'Serve handed to ${_name(_server)}.';
      },
      onResign: () {
        if (_over) return 'The game is already finished.';
        _serveTimer?.cancel();
        setState(() {
          _winner = 1;
          _recent.add('${Couple.selfName} resigned.');
        });
        return 'Match resigned. ${Couple.partnerName} takes this one.';
      },
      board: LayoutBuilder(
        builder: (context, constraints) {
          _boardSize = Size(constraints.maxWidth, constraints.maxHeight);
          return Listener(
            onPointerDown: _pointerDown,
            onPointerMove: _pointerMove,
            onPointerUp: _pointerUp,
            onPointerCancel: _pointerUp,
            child: Container(
              decoration: BoxDecoration(
                color: colors.muted,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: colors.border, width: 2),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(26),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _TablePainter(
                          paddles: _paddles,
                          ball: _ball,
                          ballRadius: _ballRadius,
                          paddleWidth: _paddleWidth,
                          paddleInset: _paddleInset,
                          colorA: Nest.partnerA(context),
                          colorB: Nest.partnerB(context),
                          ink: colors.foreground,
                          faint: colors.border,
                          ballColor: colors.background,
                        ),
                      ),
                    ),
                    Positioned(
                      top: 12,
                      left: 14,
                      child: _endLabel(Couple.partnerName),
                    ),
                    Positioned(
                      bottom: 12,
                      left: 14,
                      child: _endLabel(Couple.selfName),
                    ),
                    Positioned(top: 12, right: 14, child: _endLabel('LIVE')),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _TablePainter extends CustomPainter {
  final List<double> paddles;
  final Offset ball;
  final double ballRadius;
  final double paddleWidth;
  final double paddleInset;
  final Color colorA;
  final Color colorB;
  final Color ink;
  final Color faint;
  final Color ballColor;

  const _TablePainter({
    required this.paddles,
    required this.ball,
    required this.ballRadius,
    required this.paddleWidth,
    required this.paddleInset,
    required this.colorA,
    required this.colorB,
    required this.ink,
    required this.faint,
    required this.ballColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // Table lines: centre line and the net across the middle.
    canvas.drawLine(
      Offset(size.width / 2, 0),
      Offset(size.width / 2, size.height),
      Paint()
        ..strokeWidth = 2
        ..color = faint,
    );
    final netPaint = Paint()
      ..strokeWidth = 4
      ..color = ink;
    for (var x = 6.0; x < size.width - 6; x += 18) {
      canvas.drawLine(
        Offset(x, size.height / 2),
        Offset(math.min(x + 10, size.width - 6), size.height / 2),
        netPaint,
      );
    }
    // Paddles.
    for (final player in [0, 1]) {
      final centre = Offset(
        paddles[player] * size.width,
        player == 0 ? size.height - paddleInset : paddleInset,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: centre, width: paddleWidth, height: 13),
          const Radius.circular(7),
        ),
        Paint()..color = player == 0 ? colorA : colorB,
      );
    }
    // Ball.
    final centre = Offset(ball.dx * size.width, ball.dy * size.height);
    canvas.drawCircle(centre, ballRadius, Paint()..color = ballColor);
    canvas.drawCircle(
      centre,
      ballRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = ink,
    );
  }

  @override
  bool shouldRepaint(_TablePainter old) => true;
}

// ---------------------------------------------------------------------------
// Chess, turn-based, no clock. Rules and legality come from dartchess,
// the board widget from chessground, themed to Nest black and white.
// ---------------------------------------------------------------------------

class ChessPage extends StatefulWidget {
  const ChessPage({super.key});

  @override
  State<ChessPage> createState() => _ChessState();
}

class _ChessState extends State<ChessPage> {
  dc.Position _position = dc.Chess.initial;
  late final cg.ChessboardController _controller;
  dc.Move? _lastMove;
  dc.Side _orientation = dc.Side.white;
  final List<String> _recent = [];
  int _plies = 0;
  int? _winner; // player index, null while playing or drawn
  bool _draw = false;
  String? _endNote;
  int? _drawOfferedBy;

  bool get _over => _winner != null || _draw;
  int get _turn => _position.turn == dc.Side.white ? 0 : 1;
  int get _moveNumber => _plies ~/ 2 + 1;

  // Nest monochrome board. The approved mock inverts glyphs on pure
  // black squares, but piece images would vanish there, so the dark
  // square is Nest grey and both armies stay readable.
  static const _scheme = cg.ChessboardColorScheme(
    lightSquare: Nest.n50,
    darkSquare: Nest.n300,
    background: cg.SolidColorChessboardBackground(
      lightSquare: Nest.n50,
      darkSquare: Nest.n300,
    ),
    whiteCoordBackground: cg.SolidColorChessboardBackground(
      lightSquare: Nest.n50,
      darkSquare: Nest.n300,
      coordinates: true,
    ),
    blackCoordBackground: cg.SolidColorChessboardBackground(
      lightSquare: Nest.n50,
      darkSquare: Nest.n300,
      coordinates: true,
      orientation: dc.Side.black,
    ),
    lastMove: cg.HighlightDetails(solidColor: Color(0x552F55F5)),
    selected: cg.HighlightDetails(solidColor: Color(0x55FF6A2B)),
    validMoves: Color(0x40161619),
    validPremoves: Color(0x402F55F5),
  );

  @override
  void initState() {
    super.initState();
    _controller = cg.ChessboardController(game: _gameData());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  cg.GameData _gameData() {
    return cg.GameData(
      fen: _position.fen,
      lastMove: _lastMove,
      // Local pass-and-play: whoever is to move may move. White is
      // Couple.selfName, black is Couple.partnerName.
      playerSide: _over ? cg.PlayerSide.none : cg.PlayerSide.both,
      validMoves: dc.makeLegalMoves(_position),
      sideToMove: _position.turn,
      kingSquareInCheck: _position.isCheck
          ? _position.board.kingOf(_position.turn)
          : null,
    );
  }

  void _onMove(dc.Move move, {bool? viaDragAndDrop}) {
    if (_over || !_position.isLegal(move)) return;
    final mover = _turn;
    final (next, san) = _position.makeSan(move);
    setState(() {
      _position = next;
      _lastMove = move;
      _plies++;
      _drawOfferedBy = null; // moving declines a draw offer
      _recent.add(
        '${_plies.isOdd ? '${(_plies + 1) ~/ 2}.' : '${_plies ~/ 2}...'} '
        '${_name(mover)} played $san.',
      );
      if (_position.isCheckmate) {
        _winner = mover;
        _endNote = 'Checkmate.';
        _recent.add('${_name(mover)} wins by checkmate.');
      } else if (_position.isStalemate) {
        _draw = true;
        _endNote = 'Stalemate.';
        _recent.add('Stalemate. A draw.');
      } else if (_position.isInsufficientMaterial) {
        _draw = true;
        _endNote = 'Not enough material to mate.';
        _recent.add('Insufficient material. A draw.');
      }
    });
    _controller.updatePosition(_gameData());
  }

  void _reset() {
    setState(() {
      _position = dc.Chess.initial;
      _lastMove = null;
      _plies = 0;
      _winner = null;
      _draw = false;
      _endNote = null;
      _drawOfferedBy = null;
      _orientation = dc.Side.white;
      _recent.add('New game. ${Couple.selfName} has White.');
    });
    _controller.updatePosition(_gameData(), animate: false, resetPremove: true);
  }

  /// Captured pieces as glyphs, like the approved board's score cards.
  /// Promotion can make a count negative; clamp it, the glyph row is a
  /// glanceable summary, not an audit.
  String _capturedBy(int player) {
    const initial = {
      dc.Role.pawn: 8,
      dc.Role.knight: 2,
      dc.Role.bishop: 2,
      dc.Role.rook: 2,
      dc.Role.queen: 1,
    };
    const whiteGlyphs = {
      dc.Role.pawn: '♙',
      dc.Role.knight: '♘',
      dc.Role.bishop: '♗',
      dc.Role.rook: '♖',
      dc.Role.queen: '♕',
    };
    const blackGlyphs = {
      dc.Role.pawn: '♟',
      dc.Role.knight: '♞',
      dc.Role.bishop: '♝',
      dc.Role.rook: '♜',
      dc.Role.queen: '♛',
    };
    final board = _position.board;
    final sets = {
      dc.Role.pawn: board.pawns,
      dc.Role.knight: board.knights,
      dc.Role.bishop: board.bishops,
      dc.Role.rook: board.rooks,
      dc.Role.queen: board.queens,
    };
    // Pieces this player has taken are the opponent's missing pieces.
    final opponent = player == 0 ? board.black : board.white;
    final glyphs = player == 0 ? blackGlyphs : whiteGlyphs;
    final taken = StringBuffer();
    for (final role in initial.keys) {
      final remaining = (sets[role]! & opponent).size;
      final missing = math.max(0, initial[role]! - remaining);
      taken.write(glyphs[role]! * missing);
    }
    return taken.isEmpty ? '—' : taken.toString();
  }

  @override
  Widget build(BuildContext context) {
    return GameShell(
      title: 'Chess',
      subtitle: 'Versus. One move at a time, no clock.',
      howToPlay:
          '${Couple.selfName} plays White, ${Couple.partnerName} plays '
          'Black, on this screen. Tap a piece to see where it can go, '
          'or drag it. Castling, en passant and promotion all work; '
          'promotion asks which piece you want. Flip the board when '
          'you hand the phone over. Offer a draw and your partner '
          'accepts or just moves.',
      recentTurns: _recent,
      scores: [
        ('${Couple.selfName} took', _capturedBy(0)),
        ('${Couple.partnerName} took', _capturedBy(1)),
        ('Move', '$_moveNumber'),
      ],
      bannerPlayer: _winner ?? _turn,
      bannerText: _draw
          ? 'A draw. ${_endNote ?? ''}'
          : _winner != null
          ? '${_name(_winner!)} wins. ${_endNote ?? ''}'
          : _drawOfferedBy != null
          ? '${_name(_drawOfferedBy!)} offers a draw. '
                '${_name(_turn)}, accept below or move to decline.'
          : _position.isCheck
          ? 'Check. Your move, ${_name(_turn)}.'
          : 'Your move, ${_name(_turn)}'
                '${_turn == 0 ? ' (White)' : ' (Black)'}.',
      gameOver: _over,
      onPlayAgain: _reset,
      onPassTurn: () => _over
          ? 'The game is finished. Play again to keep going.'
          : 'No passing in chess. Move, offer a draw, or resign.',
      onResign: () {
        if (_over) return 'The game is already finished.';
        setState(() {
          _winner = 1 - _turn;
          _endNote = '${_name(_turn)} resigned.';
          _recent.add('${_name(_turn)} resigned.');
        });
        _controller.updatePosition(_gameData());
        return 'Match resigned. ${_name(_winner!)} takes this one.';
      },
      board: Column(
        children: [
          Expanded(
            child: Center(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final size = math.min(
                    constraints.maxWidth,
                    constraints.maxHeight,
                  );
                  return ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: cg.Chessboard(
                      controller: _controller,
                      size: size,
                      orientation: _orientation,
                      onMove: _onMove,
                      settings: const cg.ChessboardSettings(
                        colorScheme: _scheme,
                        enableCoordinates: true,
                        enablePremoves: false,
                        pieceShiftMethod: cg.PieceShiftMethod.either,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _actionButton(
                  context,
                  'Flip board',
                  () => setState(
                    () => _orientation = _orientation == dc.Side.white
                        ? dc.Side.black
                        : dc.Side.white,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _actionButton(
                  context,
                  _drawOfferedBy != null ? 'Accept draw' : 'Offer draw',
                  _over
                      ? null
                      : () => setState(() {
                          if (_drawOfferedBy != null) {
                            _draw = true;
                            _endNote = 'Draw agreed.';
                            _recent.add('Draw agreed.');
                            _controller.updatePosition(_gameData());
                          } else {
                            _drawOfferedBy = _turn;
                            _recent.add('${_name(_turn)} offered a draw.');
                          }
                        }),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
