# Builds the EasyRPG core for one SDK as one static library, and the
# run-time package that a game can use.
#
#   make SDK=iphonesimulator        # or SDK=iphoneos or SDK=macosx
#
# The results go to out/$(SDK)/libeasyrpg.a and out/support/rtp.
# README.md says how a host links them.
#
# SANITIZE=address or SANITIZE=thread adds that sanitizer, for the tests. The
# library then goes to out/$(SDK)-$(SANITIZE).

SDK ?= iphonesimulator
SANITIZE ?=
VARIANT := $(SDK)$(addprefix -,$(SANITIZE))
ARCH := arm64

ifeq ($(SDK),iphonesimulator)
MINIMUM_REQUIRED := 17.0
TARGET_FLAG := -target $(ARCH)-apple-ios$(MINIMUM_REQUIRED)-simulator
LD_PLATFORM := ios-simulator
CMAKE_SYSTEM := iOS
else ifeq ($(SDK),iphoneos)
MINIMUM_REQUIRED := 17.0
TARGET_FLAG := -target $(ARCH)-apple-ios$(MINIMUM_REQUIRED)
LD_PLATFORM := ios
CMAKE_SYSTEM := iOS
else ifeq ($(SDK),macosx)
MINIMUM_REQUIRED := 14.0
TARGET_FLAG := -target $(ARCH)-apple-macos$(MINIMUM_REQUIRED)
LD_PLATFORM := macos
CMAKE_SYSTEM := Darwin
else
$(error SDK must be iphoneos, iphonesimulator or macosx)
endif
TARGET_FLAG += $(addprefix -fsanitize=,$(SANITIZE))

ROOT := $(CURDIR)
SYSROOT := $(shell xcrun --sdk $(SDK) --show-sdk-path)
SDK_VERSION := $(shell xcrun --sdk $(SDK) --show-sdk-version)
DOWNLOADS := $(ROOT)/downloads
SOURCES := $(ROOT)/sources
# The source trees, which every SDK shares and no build writes to.
SRC := $(ROOT)/build/src
BUILD := $(ROOT)/build/$(VARIANT)
PREFIX := $(BUILD)/prefix
LIBDIR := $(PREFIX)/lib
# An empty file for each library that is in PREFIX.
DONE := $(BUILD)/done
OUT := $(ROOT)/out

JOBS ?= $(shell sysctl -n hw.ncpu)
# CCACHE=ccache puts ccache in front of each compile.
CCACHE ?=
CLANG := $(shell xcrun --sdk $(SDK) -f clang)
CLANGXX := $(shell xcrun --sdk $(SDK) -f clang++)
CC := $(strip $(CCACHE) $(CLANG))
CXX := $(strip $(CCACHE) $(CLANGXX))
AR := $(shell xcrun --sdk $(SDK) -f ar)
RANLIB := $(shell xcrun --sdk $(SDK) -f ranlib)
LD := $(shell xcrun --sdk $(SDK) -f ld)
TARGETFLAGS := -isysroot $(SYSROOT) $(TARGET_FLAG)
CFLAGS := $(TARGETFLAGS) -O2
CURL := curl -fL --retry 5 --retry-all-errors --retry-delay 10 \
	--connect-timeout 20 --speed-limit 1000 --speed-time 30

CONFIGURE_ENV := \
	PKG_CONFIG_LIBDIR=$(LIBDIR)/pkgconfig \
	CC="$(CC)" CXX="$(CXX)" AR="$(AR)" RANLIB="$(RANLIB)" \
	CFLAGS="$(CFLAGS)" CXXFLAGS="$(CFLAGS)" \
	CPPFLAGS="$(TARGETFLAGS) -I$(PREFIX)/include" LDFLAGS="$(TARGETFLAGS) -L$(LIBDIR)"

CONFIGURE_ARGS := --prefix=$(PREFIX) --host=aarch64-apple-darwin \
	--enable-static --disable-shared --disable-dependency-tracking

CMAKE_ARGS := \
	-DCMAKE_INSTALL_PREFIX=$(PREFIX) \
	-DCMAKE_PREFIX_PATH=$(PREFIX) \
	-DCMAKE_FIND_ROOT_PATH=$(PREFIX) \
	-DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=BOTH \
	-DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=BOTH \
	-DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=ONLY \
	-DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local" \
	-DCMAKE_SYSTEM_NAME=$(CMAKE_SYSTEM) \
	-DCMAKE_SYSTEM_PROCESSOR=$(ARCH) \
	-DCMAKE_OSX_ARCHITECTURES=$(ARCH) \
	-DCMAKE_OSX_SYSROOT=$(SYSROOT) \
	-DCMAKE_OSX_DEPLOYMENT_TARGET=$(MINIMUM_REQUIRED) \
	-DCMAKE_BUILD_TYPE=Release \
	-DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
	-DBUILD_SHARED_LIBS=OFF \
	$(if $(CCACHE),-DCMAKE_C_COMPILER_LAUNCHER=$(CCACHE) -DCMAKE_CXX_COMPILER_LAUNCHER=$(CCACHE))
CMAKE := PKG_CONFIG_LIBDIR=$(LIBDIR)/pkgconfig cmake -G Ninja

.PHONY: all core support libraries
.DELETE_ON_ERROR:

all: core support

# ---------------------------------------------------------------------
# The libraries. $(call source,<name>,<file>,<sha256>,<folder URLs>) gives
# build/src/<name>, which depends on the archive in downloads/. The archive
# comes from the first URL that has the right file.
# ---------------------------------------------------------------------
define source
$(DOWNLOADS)/$(2):
	@mkdir -p $$(dir $$@)
	for url in $(4); do \
		$$(CURL) -o $$@.part $$$$url/$(2) && \
			echo "$(3)  $$@.part" | shasum -a 256 -c && mv $$@.part $$@ && exit 0; \
	done; echo "error: no site has the right $(2)"; exit 1

$(SRC)/$(1)/.extracted: $(DOWNLOADS)/$(2)
	echo "$(3)  $$<" | shasum -a 256 -c
	rm -rf $$(dir $$@)
	mkdir -p $$(dir $$@)
	tar -xf $$< --strip-components 1 -C $$(dir $$@)
	touch $$@
endef

# $(call cmake_library,<name>,<cmake options>,<libraries it needs>)
define cmake_library
LIBRARIES += $(1)
$(DONE)/$(1): $(SRC)/$(1)/.extracted $(addprefix $(DONE)/,$(3))
	$$(CMAKE) -S $(SRC)/$(1) -B $(BUILD)/$(1) $$(CMAKE_ARGS) \
		-DCMAKE_C_FLAGS="$$(TARGET_FLAG)" -DCMAKE_CXX_FLAGS="$$(TARGET_FLAG)" $(2)
	cmake --build $(BUILD)/$(1) -j $$(JOBS)
	cmake --install $(BUILD)/$(1)
	@mkdir -p $$(dir $$@) && touch $$@
endef

# $(call configure_library,<name>,<configure options>,<libraries it needs>)
define configure_library
LIBRARIES += $(1)
$(DONE)/$(1): $(SRC)/$(1)/.extracted $(addprefix $(DONE)/,$(3))
	rm -rf $(BUILD)/$(1) && mkdir -p $(BUILD)/$(1)
	cd $(BUILD)/$(1) && $$(CONFIGURE_ENV) $(SRC)/$(1)/configure $$(CONFIGURE_ARGS) $(2)
	$$(MAKE) -C $(BUILD)/$(1) -j$$(JOBS)
	$$(MAKE) -C $(BUILD)/$(1) install
	@mkdir -p $$(dir $$@) && touch $$@
endef

# $(call meson_library,<name>,<meson options>)
define meson_library
LIBRARIES += $(1)
$(DONE)/$(1): $(SRC)/$(1)/.extracted $(BUILD)/meson-cross.ini
	rm -rf $(BUILD)/$(1)
	PKG_CONFIG_LIBDIR=$(LIBDIR)/pkgconfig meson setup $(BUILD)/$(1) $(SRC)/$(1) \
		--cross-file $(BUILD)/meson-cross.ini --prefix $(PREFIX) --libdir lib \
		--buildtype release -Ddefault_library=static $(2)
	ninja -C $(BUILD)/$(1) -j $$(JOBS) install
	@mkdir -p $$(dir $$@) && touch $$@
endef

comma := ,
empty :=
space := $(empty) $(empty)
meson_list = [$(subst $(space),$(comma) ,$(patsubst %,'%',$(1)))]

$(BUILD)/meson-cross.ini: $(ROOT)/Makefile
	@mkdir -p $(dir $@)
	@printf '%s\n' \
		"[binaries]" \
		"c = $(call meson_list,$(CC))" \
		"cpp = $(call meson_list,$(CXX))" \
		"ar = '$(AR)'" \
		"ranlib = '$(RANLIB)'" \
		"pkg-config = 'pkg-config'" \
		"[built-in options]" \
		"c_args = $(call meson_list,$(TARGETFLAGS))" \
		"c_link_args = $(call meson_list,$(TARGETFLAGS))" \
		"cpp_args = $(call meson_list,$(TARGETFLAGS))" \
		"cpp_link_args = $(call meson_list,$(TARGETFLAGS))" \
		"[properties]" \
		"needs_exe_wrapper = true" \
		"[host_machine]" \
		"system = 'darwin'" \
		"cpu_family = 'aarch64'" \
		"cpu = '$(ARCH)'" \
		"endian = 'little'" > $@

GITHUB := https://github.com
# $(call xiph,<folder>)
xiph = https://downloads.xiph.org/releases/$(1) https://ftp.osuosl.org/pub/xiph/releases/$(1)

$(eval $(call source,libpng,libpng-1.6.59.tar.xz,d80dd2a38a37f803cb9b6ac7b14bd6e74ddc3b654780a8380bdf93523fdb4389,https://download.sourceforge.net/libpng https://distfiles.macports.org/libpng))
$(eval $(call cmake_library,libpng,-DPNG_SHARED=OFF -DPNG_TOOLS=OFF -DPNG_TESTS=OFF -DPNG_FRAMEWORK=OFF))

$(eval $(call source,freetype,freetype-2.15.0.tar.xz,93cd47eb719c325107f2d3cf087d06299e944c3b48a40b55537302304dea1dd5,https://download.savannah.gnu.org/releases/freetype https://download.sourceforge.net/freetype))
$(eval $(call cmake_library,freetype,-DFT_DISABLE_BZIP2=ON -DFT_DISABLE_BROTLI=ON -DFT_DISABLE_HARFBUZZ=ON -DFT_DISABLE_HVF=ON,libpng))

$(eval $(call source,pixman,pixman-0.46.4.tar.gz,d09c44ebc3bd5bee7021c79f922fe8fb2fb57f7320f55e97ff9914d2346a591c,https://cairographics.org/releases https://xorg.freedesktop.org/archive/individual/lib))
$(eval $(call meson_library,pixman,-Dtests=disabled -Ddemos=disabled -Dlibpng=disabled -Dgtk=disabled -Dopenmp=disabled))

$(eval $(call source,expat,expat-2.11.0.tar.bz2,e4fad0deffe151dbb4ba23226211a4c607765bebfbe02772db3644a928482777,$(GITHUB)/libexpat/libexpat/releases/download/R_2_11_0))
$(eval $(call cmake_library,expat,-DEXPAT_BUILD_TOOLS=OFF -DEXPAT_BUILD_EXAMPLES=OFF -DEXPAT_BUILD_TESTS=OFF -DEXPAT_BUILD_DOCS=OFF -DEXPAT_SHARED_LIBS=OFF))

$(eval $(call source,inih,r63.tar.gz,5d7967de62c5bfdc4f9f5ab06ce44c9e498bae021c7dac5792c0696e76aa9963,$(GITHUB)/benhoyt/inih/archive/refs/tags))
$(eval $(call meson_library,inih))

$(eval $(call source,json,json.tar.xz,42f6e95cad6ec532fd372391373363b62a14af6d771056dbfc86160e6dfff7aa,$(GITHUB)/nlohmann/json/releases/download/v3.12.0))
$(eval $(call cmake_library,json,-DJSON_BuildTests=OFF))

$(eval $(call source,fmt,fmt-12.2.1.zip,870a49acec5bcdab236aeea834ebd7f0b8548a7d8cea33c996b6873a37f2d50c,$(GITHUB)/fmtlib/fmt/releases/download/12.2.1))
$(eval $(call cmake_library,fmt,-DFMT_DOC=OFF -DFMT_TEST=OFF))

$(eval $(call source,libogg,libogg-1.3.6.tar.xz,5c8253428e181840cd20d41f3ca16557a9cc04bad4a3d04cce84808677fa1061,$(call xiph,ogg)))
$(eval $(call cmake_library,libogg,-DBUILD_TESTING=OFF -DINSTALL_DOCS=OFF))

$(eval $(call source,libvorbis,libvorbis-1.3.7.tar.xz,b33cc4934322bcbf6efcbacf49e3ca01aadbea4114ec9589d1b1e9d20f72954b,$(call xiph,vorbis)))
$(eval $(call cmake_library,libvorbis,,libogg))

$(eval $(call source,opus,opus-1.6.1.tar.gz,6ffcb593207be92584df15b32466ed64bbec99109f007c82205f0194572411a1,$(call xiph,opus)))
$(eval $(call cmake_library,opus,-DOPUS_DISABLE_INTRINSICS=ON))

$(eval $(call source,opusfile,opusfile-0.12.tar.gz,118d8601c12dd6a44f52423e68ca9083cc9f2bfe72da7a8c1acb22a80ae3550b,$(GITHUB)/xiph/opusfile/releases/download/v0.12))
$(eval $(call configure_library,opusfile,--disable-http --disable-examples --disable-doc,opus libogg))

$(eval $(call source,mpg123,mpg123-1.34.1.tar.bz2,e96ff1978a60511fa2e23c06bcd056d81f57e2a11de7d3dcbbaca71975fcb0ad,https://www.mpg123.de/download https://download.sourceforge.net/mpg123))
$(eval $(call configure_library,mpg123,--with-cpu=generic --disable-int-quality --disable-components --enable-libmpg123))

$(eval $(call source,libxmp-lite,libxmp-lite-4.7.4.tar.gz,d4b6108b6e8c7ecc106403bc4bab28fb46686867a7b5247567371ad557634c12,$(GITHUB)/libxmp/libxmp/releases/download/libxmp-4.7.4))
$(eval $(call cmake_library,libxmp-lite,-DBUILD_STATIC=ON -DBUILD_SHARED=OFF))

$(eval $(call source,speexdsp,speexdsp-1.2.1.tar.gz,8c777343e4a6399569c72abc38a95b24db56882c83dbdb6c6424a5f4aeb54d3d,$(call xiph,speex)))
$(eval $(call configure_library,speexdsp,--disable-neon --disable-examples))

# FluidSynth plays MIDI music with a sound font of the host. Its math header
# is a second download. Only the library is built, because the command-line
# program cannot be installed for iOS.
$(eval $(call source,fluidsynth,v2.6.4.tar.gz,ee31ce876b17ab2d0e65f8f53269e99994e9b0621bf870dfdd1d2da750a10f9f,$(GITHUB)/FluidSynth/fluidsynth/archive/refs/tags))
$(eval $(call source,gcem,012ae73c6d0a2cb09ffe86475f5c6fba3926e200.tar.gz,34ab0ee87a9eb26d3087fa9b49c2572ea8ee03db0c9705b83648301a3a3fc172,$(GITHUB)/kthohr/gcem/archive))
FLUIDSYNTH_OFF := openmp signalsmith libsndfile aufile readline network ipv6 ladspa \
	dbus systemd pulseaudio pipewire jack alsa oss portaudio sdl3 midishare \
	coreaudio coremidi framework
LIBRARIES += fluidsynth

$(DONE)/fluidsynth: $(SRC)/fluidsynth/.extracted $(SRC)/gcem/.extracted
	$(CMAKE) -S $(SRC)/fluidsynth -B $(BUILD)/fluidsynth $(CMAKE_ARGS) \
		-DCMAKE_C_FLAGS="$(TARGET_FLAG)" -DCMAKE_CXX_FLAGS="$(TARGET_FLAG)" \
		-DCMAKE_MACOSX_BUNDLE=OFF -DGCEM_INCLUDE_DIR=$(SRC)/gcem/include \
		-DDEFAULT_SOUNDFONT= -Dosal=cpp11 -Denable-native-dls=ON -Denable-threads=ON \
		$(patsubst %,-Denable-%=OFF,$(FLUIDSYNTH_OFF))
	cmake --build $(BUILD)/fluidsynth -j $(JOBS) --target libfluidsynth
	cmake --install $(BUILD)/fluidsynth --component fluidsynth_development
	@# Its cmake package names the program too. Without the package, the
	@# Player finds the library itself.
	rm -rf $(LIBDIR)/cmake/fluidsynth
	@mkdir -p $(dir $@) && touch $@

# ICU. liblcf converts the text of a game from the code page of its
# country with it. The converters are in the data, and
# icu-data-filter.json keeps those and leaves the rest out.
#
# The build runs ICU's own tools, so it builds them for this computer
# first. ICU can choose its data only from the data sources, which are a
# second download.
$(eval $(call source,icu,icu4c-79.1-sources.tgz,06fa63ecb521048f8082f12ad988f6b678d90cbd88aafce24cbc94902b191d99,$(GITHUB)/unicode-org/icu/releases/download/release-79.1))
$(eval $(call source,icu-data,icu4c-79.1-data.zip,b3a430009bb5fab77b1a4b98fab85cc8f887e26d4e4166121724298ae14d7224,$(GITHUB)/unicode-org/icu/releases/download/release-79.1))
ICU_NATIVE := $(ROOT)/build/icu-native
ICU_ARGS := --enable-static --disable-shared --disable-tests --disable-samples \
	--disable-dyload --disable-extras --disable-icuio --with-data-packaging=static
LIBRARIES += icu

$(SRC)/icu/.data: $(SRC)/icu/.extracted $(SRC)/icu-data/.extracted
	rm -rf $(SRC)/icu/source/data
	cp -R $(SRC)/icu-data $(SRC)/icu/source/data
	touch $@

$(ICU_NATIVE)/.built: $(SRC)/icu/.data $(ROOT)/icu-data-filter.json
	rm -rf $(ICU_NATIVE) && mkdir -p $(ICU_NATIVE)
	cd $(ICU_NATIVE) && env -u SDKROOT ICU_DATA_FILTER_FILE=$(ROOT)/icu-data-filter.json \
		CC="$(strip $(CCACHE) clang)" CXX="$(strip $(CCACHE) clang++)" $(SRC)/icu/source/configure $(ICU_ARGS)
	env -u SDKROOT $(MAKE) -C $(ICU_NATIVE) -j$(JOBS)
	touch $@

$(DONE)/icu: $(ICU_NATIVE)/.built
	rm -rf $(BUILD)/icu && mkdir -p $(BUILD)/icu
	cd $(BUILD)/icu && $(CONFIGURE_ENV) ICU_DATA_FILTER_FILE=$(ROOT)/icu-data-filter.json \
		$(SRC)/icu/source/configure --prefix=$(PREFIX) --host=aarch64-apple-darwin \
		$(ICU_ARGS) --disable-tools --with-cross-build=$(ICU_NATIVE)
	$(MAKE) -C $(BUILD)/icu -j$(JOBS)
	$(MAKE) -C $(BUILD)/icu install
	@# --disable-tools also leaves out the data, so the install has only
	@# the empty stub of libicudata.a.
	$(MAKE) -C $(BUILD)/icu/data
	cp $(BUILD)/icu/lib/libicudata.a $(LIBDIR)/libicudata.a
	@mkdir -p $(dir $@) && touch $@

libraries: $(addprefix $(DONE)/,$(LIBRARIES))

# ---------------------------------------------------------------------
# liblcf (submodule) with its patches on a copy, which reads the files of
# a game.
# ---------------------------------------------------------------------
LCF_PATCHES := $(sort $(wildcard $(ROOT)/patches/liblcf-*.patch))

$(SRC)/liblcf/.patched: $(LCF_PATCHES) $(SOURCES)/liblcf/CMakeLists.txt
	rm -rf $(SRC)/liblcf && mkdir -p $(SRC)/liblcf
	git -C $(SOURCES)/liblcf archive HEAD | tar -x -C $(SRC)/liblcf
	for patch in $(LCF_PATCHES); do patch -d $(SRC)/liblcf -p1 < $$patch || exit 1; done
	touch $@

$(DONE)/liblcf: $(SRC)/liblcf/.patched $(DONE)/expat $(DONE)/inih $(DONE)/icu
	$(CMAKE) -S $(SRC)/liblcf -B $(BUILD)/liblcf $(CMAKE_ARGS) \
		-DCMAKE_C_FLAGS="$(TARGET_FLAG)" -DCMAKE_CXX_FLAGS="$(TARGET_FLAG)" \
		-DLIBLCF_UPDATE_MIMEDB=OFF -DLIBLCF_ENABLE_TOOLS=OFF -DLIBLCF_ENABLE_TESTS=OFF
	cmake --build $(BUILD)/liblcf -j $(JOBS)
	cmake --install $(BUILD)/liblcf
	@mkdir -p $(dir $@) && touch $@

# ---------------------------------------------------------------------
# EasyRPG Player (submodule) with its patches on a copy, and src/.
# ---------------------------------------------------------------------
PLAYER_PATCHES := $(sort $(wildcard $(ROOT)/patches/easyrpg-player-*.patch))

$(SRC)/player/.patched: $(PLAYER_PATCHES) $(SOURCES)/easyrpg-player/CMakeLists.txt
	rm -rf $(SRC)/player && mkdir -p $(SRC)/player
	git -C $(SOURCES)/easyrpg-player archive HEAD | tar -x -C $(SRC)/player
	for patch in $(PLAYER_PATCHES); do patch -d $(SRC)/player -p1 < $$patch || exit 1; done
	touch $@

PLAYER_ARCHIVE := $(BUILD)/player/libeasyrpg_host.a

.PHONY: player
# Runs each time, because only cmake knows which files changed.
player: $(SRC)/player/.patched $(DONE)/liblcf libraries
	$(CMAKE) -S $(SRC)/player -B $(BUILD)/player $(CMAKE_ARGS) \
		-DCMAKE_C_FLAGS="$(TARGET_FLAG)" -DCMAKE_CXX_FLAGS="$(TARGET_FLAG)" \
		-DPLAYER_TARGET_PLATFORM=host -DPLAYER_HOST_SOURCE_DIR=$(ROOT)/src \
		-DPLAYER_ENABLE_TESTS=OFF \
		-DPLAYER_WITH_HARFBUZZ=OFF -DPLAYER_WITH_LHASA=OFF \
		-DPLAYER_WITH_NATIVE_MIDI=OFF -DPLAYER_WITH_FLUIDSYNTH=ON \
		-DPLAYER_WITH_FLUIDLITE=OFF -DPLAYER_WITH_WILDMIDI=OFF \
		-DPLAYER_WITH_LIBSNDFILE=OFF -DPLAYER_WITH_SAMPLERATE=OFF
	cmake --build $(BUILD)/player -j $(JOBS)

# ---------------------------------------------------------------------
# libeasyrpg.a: the whole core as one relocatable object.
#
# `ld -r` with a list of the names to keep makes every other name local.
# An app can then link this core next to another engine that has its own
# copy of FreeType or libpng, and neither one binds to the other.
# ---------------------------------------------------------------------
MERGE := $(BUILD)/merge
EXPORTS := $(MERGE)/exports.txt
CORE_LIB := $(OUT)/$(VARIANT)/libeasyrpg.a
LD_R := $(LD) -r -arch $(ARCH) \
	-platform_version $(LD_PLATFORM) $(MINIMUM_REQUIRED) $(SDK_VERSION) -syslibroot $(SYSROOT) \
	-exported_symbols_list $(EXPORTS)

CORE_ARCHIVES := $(addprefix $(LIBDIR)/, \
	liblcf.a libicui18n.a libicuuc.a libicudata.a libexpat.a libinih.a \
	libpng16.a libfreetype.a libpixman-1.a libfmt.a \
	libvorbisfile.a libvorbis.a libopusfile.a libopus.a libogg.a \
	libmpg123.a libxmp-lite.a libspeexdsp.a libfluidsynth.a)

core: player
	@ruby $(ROOT)/tools/licenses.rb check $(notdir $(CORE_ARCHIVES))
	@rm -rf $(MERGE) $(CORE_LIB)
	@mkdir -p $(MERGE) $(dir $(CORE_LIB))
	@grep -oE '\beasyrpg_[a-z_]+\(' $(ROOT)/src/easyrpg_core.h | sed 's/($$//; s/^/_/' | sort -u > $(EXPORTS)
	$(LD_R) -u _easyrpg_start $(PLAYER_ARCHIVE) $(CORE_ARCHIVES) -o $(MERGE)/pass1.o
	@# `ld -r` keeps a common (a C global with no value) external even
	@# when the keep list leaves it out, and has no option to turn it into
	@# data. So a second pass gives each common a zero-filled definition
	@# of its own size and alignment, which the keep list makes local.
	@nm -m $(MERGE)/pass1.o | awk '$$2 == "(common)" && / external / { \
	    a = 0; if ($$3 == "(alignment") { a = $$4; sub(/.*\^/, "", a); sub(/\)/, "", a) } \
	    printf ".globl %s\n.zerofill __DATA,__common,%s,0x%s,%s\n", $$NF, $$NF, $$1, a }' \
	    > $(MERGE)/commons.s
	@$(CC) $(TARGETFLAGS) -c $(MERGE)/commons.s -o $(MERGE)/commons.o
	$(LD_R) $(MERGE)/pass1.o $(MERGE)/commons.o -o $(MERGE)/libeasyrpg.o
	@nm -gm $(MERGE)/libeasyrpg.o | grep -v '(undefined)' | awk '{print $$NF}' | sort -u > $(MERGE)/exported.txt
	@diff -u $(EXPORTS) $(MERGE)/exported.txt || { \
	    echo "error: $(CORE_LIB) must export the names in easyrpg_core.h and no other name"; exit 1; }
	@$(AR) rcs $(CORE_LIB) $(MERGE)/libeasyrpg.o
	@ls -l $(CORE_LIB)

# ---------------------------------------------------------------------
# EasyRPG's own run-time package (submodule). It has the file names of
# the RPG Maker 2000 and 2003 packages, so a game that came without the
# package of its maker still finds each picture and sound.
# ---------------------------------------------------------------------
support:
	rm -rf $(OUT)/support/rtp
	mkdir -p $(OUT)/support/rtp
	git -C $(SOURCES)/rtp archive HEAD | tar -x -C $(OUT)/support/rtp --exclude '.*'
