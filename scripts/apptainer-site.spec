# Site evaluation recipe. Build through ./check rpm for toolchain and payload checks.
%global debug_package %{nil}
%global _build_id_links none
%define dest /opt/apptainer-site/%{version}
%define cfg /etc/opt/apptainer-site/%{version}
%define state /var/opt/apptainer-site/%{version}
Name: apptainer-site
Version: 1.6.1
Release: 1%{?dist}
Summary: Non-setuid Apptainer for site evaluation
License: Apache-2.0 AND BSD-2-Clause AND BSD-3-Clause AND BSD-3-Clause-LBNL AND ISC AND MIT AND MPL-2.0 AND Unlicense
URL: https://apptainer.org
Source0: apptainer-%{version}.tar.gz
BuildRequires: gcc
BuildRequires: make
BuildRequires: libseccomp-devel
BuildRequires: pkgconfig
%if 0%{?suse_version}
Requires: squashfs
%else
Requires: squashfs-tools
%endif
Requires: squashfuse

%description
Parallel installation for site testing. Uses the site's FUSE and SquashFS tools.
The administrator controls activation through PATH or a module.

%prep
%setup -q -n apptainer-%{version}

%build
test "$GOFIPS140" = v1.0.0
export GOPROXY=off GOTOOLCHAIN=local GOWORK=off
export GIT_CEILING_DIRECTORIES="$(dirname "$PWD")"
export GOFLAGS="$GOFLAGS -buildvcs=false"
./mconfig --without-suid -V %{version} --prefix=%{dest} \
    --sysconfdir=%{cfg} --localstatedir=%{state} --sharedstatedir=%{state}
make -C builddir -j${GOMAXPROCS:-2}

%install
make -C builddir DESTDIR="%{buildroot}" install

%files
%{dest}
%dir %{cfg}
%config(noreplace) %{cfg}/apptainer
%{state}
%license LICENSE.md LICENSE_DEPENDENCIES.md LICENSE_THIRD_PARTY.md
