# Copyright 1999-2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

inherit cmake desktop linux-mod-r1 xdg

# Converts 1_beta8_rc1 -> B8-rc1 and 1_beta8 -> B8
MY_PV="${PV/1_beta/B}"
MY_PV="${MY_PV/_rc/-rc}"

DESCRIPTION="A low latency KVM FrameRelay implementation for guests with VGA PCI Passthrough"
HOMEPAGE="https://looking-glass.io https://github.com/gnif/LookingGlass"

if [[ "${PV}" == *9999* ]]; then
	inherit git-r3
	EGIT_REPO_URI="https://github.com/gnif/LookingGlass.git"
else
	SRC_URI="https://looking-glass.io/artifact/${MY_PV}/source -> ${P}.tar.gz"
	S="${WORKDIR}/${PN}-${MY_PV}"
	KEYWORDS="~amd64"
fi

LICENSE="GPL-2"
SLOT="0"
IUSE="binutils gnome +kvmfr pipewire pulseaudio wayland X"
REQUIRED_USE="|| ( wayland X )"

RDEPEND="
	dev-libs/libconfig
	dev-libs/nettle
	media-libs/freetype
	media-libs/fontconfig
	media-libs/libsdl2
	media-libs/sdl2-ttf
	virtual/glu
	media-libs/libsamplerate
	binutils? ( sys-devel/binutils )
	X? (
		x11-libs/libX11
		x11-libs/libXfixes
		x11-libs/libXi
		x11-libs/libXinerama
		x11-libs/libXScrnSaver
		x11-libs/libXpresent
	)
	wayland? (
		dev-libs/wayland
		gui-libs/libdecor
	)
	pulseaudio? ( media-libs/libpulse )
	pipewire? ( media-video/pipewire )
	gnome? ( gui-libs/libdecor )
"

DEPEND="
	${RDEPEND}
	app-emulation/spice-protocol
	wayland? ( dev-libs/wayland-protocols )
"

BDEPEND="
	virtual/pkgconfig
	wayland? ( dev-util/wayland-scanner )
"

CMAKE_USE_DIR="${S}/client"

pkg_setup() {
	use kvmfr && linux-mod-r1_pkg_setup
}

src_prepare() {
	cmake_src_prepare
	sed -i 's/-Werror//g' client/CMakeLists.txt common/CMakeLists.txt || die
}

src_configure() {
	local mycmakeargs=(
		-DENABLE_BACKTRACE=$(usex binutils)
		-DENABLE_X11=$(usex X)
		-DENABLE_WAYLAND=$(usex wayland)
		-DENABLE_PIPEWIRE=$(usex pipewire)
		-DENABLE_PULSEAUDIO=$(usex pulseaudio)
		-DENABLE_LIBDECOR=$(usex gnome)
	)
	cmake_src_configure
}

src_compile() {
	cmake_src_compile

	if use kvmfr; then
		local modlist=(
			kvmfr=misc:"${S}/module"
		)
		local modargs=(
			KDIR="${KV_OUT_DIR}"
		)
		linux-mod-r1_src_compile
	fi
}

src_install() {
	einstalldocs
	dobin "${BUILD_DIR}/looking-glass-client"
	newicon -s 128 "${S}/resources/icon-128x128.png" looking-glass-client.png

	if use X && ! use wayland || ! use X && use wayland; then
		domenu "${FILESDIR}/LookingGlass.desktop"
	fi

	if use X && use wayland; then
		domenu "${FILESDIR}/LookingGlass-X.desktop"
		newmenu "${FILESDIR}/LookingGlass.desktop" LookingGlass-Wayland.desktop
	fi

	use kvmfr && linux-mod-r1_src_install
}

pkg_postinst() {
	xdg_pkg_postinst
	use kvmfr && linux-mod-r1_pkg_postinst

	if use X && ! use wayland || ! use X && use wayland; then
		ewarn "The desktop file is located at /usr/share/applications/LookingGlass.desktop"
	fi
	if use X && use wayland; then
		ewarn "The desktop files are located at /usr/share/applications/LookingGlass-X.desktop and LookingGlass-Wayland.desktop"
	fi
	ewarn "Use Right Control (Control_R) as the modifier key if your laptop lacks ScrLk."
	ewarn "More information: https://looking-glass.io"
}

