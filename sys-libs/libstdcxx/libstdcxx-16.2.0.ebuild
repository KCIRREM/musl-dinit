# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

inherit flag-o-matic multilib-minimal toolchain-funcs

DESCRIPTION="GNU C++ Standard Library (standalone runtime and headers)"
HOMEPAGE="https://gcc.gnu.org/onlinedocs/libstdc++/"
SRC_URI="mirror://gnu/gcc/gcc-${PV}/gcc-${PV}.tar.xz"
S="${WORKDIR}/gcc-${PV}"

LICENSE="GPL-3+ LGPL-3+ gcc-runtime-library-exception-3.1"
SLOT="0"
KEYWORDS="amd64"
IUSE="hardened nls static-libs"

DEPEND="
	sys-libs/glibc[${MULTILIB_USEDEP}]
	>=llvm-runtimes/libgcc-18[${MULTILIB_USEDEP}]
"
RDEPEND="
	${DEPEND}
	!sys-devel/gcc
"
BDEPEND="
	app-arch/xz-utils
	llvm-core/clang
	nls? ( sys-devel/gettext )
"

# sed wrapper that dies if the pattern is absent, so a version bump that
# changes the source can't silently turn a patch into a no-op.
# Usage: gcc_sed <file> <ERE that must match> <sed args...>
gcc_sed() {
	local file=$1 pattern=$2
	shift 2
	[[ -f ${file} ]] || die "${file}: no such file"
	grep -qE -- "${pattern}" "${file}" \
		|| die "${file}: '${pattern}' not found (patch obsolete?)"
	sed -i "$@" "${file}" || die "sed failed on ${file}"
}

src_prepare() {
	default

	# 1. Clang rejects [[noreturn]] on a definition when the first
	#    declaration lacks it.
	gcc_sed libstdc++-v3/src/c++11/assert_fail.cc '\[\[(__noreturn__|noreturn)\]\]' \
		-e 's/\[\[__noreturn__\]\]//g' \
		-e 's/\[\[noreturn\]\]//g'

	# 2. Clang spells GCC's rdseed builtins differently. Rename, don't
	#    reimplement in inline asm.
	gcc_sed libstdc++-v3/src/c++11/random.cc '__builtin_ia32_rdseed_(si|di)_step' \
		-e 's/__builtin_ia32_rdseed_si_step/__builtin_ia32_rdseed32_step/g' \
		-e 's/__builtin_ia32_rdseed_di_step/__builtin_ia32_rdseed64_step/g'

	# 3. Strip GCC-only flags from the Makefile templates. No-op if the flags
	#    aren't there, which is fine: the goal is that they're absent.
	#    (If configure still injects them, grep configure/acinclude.m4.)
	find libstdc++-v3 -name 'Makefile.*' -exec sed -i \
		-e 's/-gno-as-loc-support//g' \
		-e 's/-fcontracts//g' {} + || die

	# 4. Clang rejects a mismatched noexcept on explicit template
	#    instantiations. noexcept does not affect the mangled name here.
	gcc_sed libstdc++-v3/src/c++17/string-inst.cc ' noexcept;' \
		-e 's/ noexcept;/;/g'

	# 5. (removed) GCC >= 16.x (r16-8714) compiles the std/std.compat module
	#    interface units into libstdc++ via explicit std.lo/std.compat.lo
	#    rules in src/c++23/Makefile.in. Those rules fall back to an empty
	#    translation unit if the compile fails (expected with clang), so
	#    nothing needs to be stripped. "Cannot compile std module" in the
	#    build log is that fallback working, not an error.

	# 6. Drop GCC 16's experimental -fcontracts runtime objects from the
	#    object lists. contract26.lo also has its own per-file rule
	#    ("contract26.lo: contract26.cc"), so skip lines that define a target
	#    or the rule is left as a bare ": contract26.cc". The orphaned rule is
	#    harmless since nothing depends on it any more.
	gcc_sed libstdc++-v3/src/experimental/Makefile.in '\bcontract(26)?\.lo' \
		-e '/^contract26\.lo:/!s/\bcontract26\.lo//g' \
		-e '/^contract\.lo:/!s/\bcontract\.lo//g'

	# Sanity check for 6: if those names were also rule targets, the seds
	# leave a bare ": prereq" line and make will refuse to parse the file.
	local f=libstdc++-v3/src/experimental/Makefile.in
	if grep -qE '^[[:space:]]*:' "${f}"; then
		grep -nE '^[[:space:]]*:' "${f}" >&2
		die "${f}: sed left an empty rule target; patch 6 needs rework"
	fi

	ln -s gthr-posix.h libgcc/gthr-default.h || die
}

multilib_src_configure() {
	# No LTO (this library is built without it) and no libc++ leakage.
	filter-lto
	filter-ldflags '-flto*'
	filter-flags '-D_LIBCPP_*' '-stdlib=*' '-Werror*'
	filter-ldflags '-stdlib=*'

	# Configure's C++ link tests would otherwise try -lstdc++, which doesn't
	# exist yet on a gcc-less system.
	append-ldflags -nostdlib++

	# 2. Link compiler-rt builtins via -L and -l so libtool passes it to the
	#    final shared library link rather than nesting .a inside convenience .a
	local rtlib
	rtlib="$(${CC:-clang} ${CFLAGS} --rtlib=compiler-rt --print-libgcc-file-name)" || die
	append-ldflags "-L$(dirname "${rtlib}")" "-l:$(basename "${rtlib}")"

	# gnu.ver now exports the std/std.compat module init symbols. When clang
	# can't build those modules (the empty fallback), lld treats the missing
	# versioned symbols as a hard error by default.
	if tc-ld-is-lld; then
		append-ldflags -Wl,--undefined-version
	fi

	if use hardened; then
		# Only hardens the library build itself; it does not change the
		# installed headers or user code.
		append-cxxflags -D_GLIBCXX_ASSERTIONS
	fi

	local -x CC="${CC:-clang} -fno-lto"
	local -x CXX="${CXX:-clang++} -fno-lto -nostdinc++ \
		-Wno-init-priority-reserved -Wno-invalid-constexpr \
		-Qunused-arguments -Wno-unused-command-line-argument"

	local myeconfargs=(
		--disable-multilib
		--disable-libstdcxx-pch
		--disable-werror
		--enable-shared
		$(use_enable static-libs static)
		$(use_enable nls)
		--enable-clocale=$(usex elibc_glibc gnu generic)
		--with-gxx-include-dir="${EPREFIX}/usr/include/c++/${PV}"
		# Uncomment if the build fails in libbacktrace (loses <stacktrace>):
		# --disable-libstdcxx-backtrace
	)

	ECONF_SOURCE="${S}/libstdc++-v3" econf "${myeconfargs[@]}"
}

multilib_src_compile() {
	emake
}

multilib_src_install() {
	emake DESTDIR="${D}" install
}

multilib_src_install_all() {
	find "${ED}" -name '*.la' -delete || die
	# /usr/share/gcc-${PV} is intentionally kept: it holds the GDB
	# pretty-printers that the installed libstdc++.so.*-gdb.py refers to.

	# 1. Create a stable /usr/include/c++/current symlink so Clang's config
	#    never breaks when libstdcxx is upgraded to a new version (e.g. 16.3.0).
	dosym "${PV}" "/usr/include/c++/current"

	# 2. Install a drop-in Clang config snippet pointing to the libstdc++ headers.
	#    Clang won't auto-detect /usr/include/c++ without a GCC crtbegin.o directory.
	insinto /etc/clang
	newins - libstdcxx.cfg <<-EOF
		-isystem ${EPREFIX}/usr/include/c++/current
		-isystem ${EPREFIX}/usr/include/c++/current/${CHOST}
	EOF
}

pkg_postinst() {
	elog "With no gcc installed, clang may not auto-detect libstdc++ headers."
	elog "Test with: echo '#include <iostream>' | clang++ -x c++ -fsyntax-only -"
	elog "If it fails, add --gcc-install-dir=... or an -isystem entry for"
	elog "${EPREFIX}/usr/include/c++/${PV} to a config file in /etc/clang/."
}
