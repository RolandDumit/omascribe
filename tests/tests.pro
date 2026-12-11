QT += core gui concurrent quick widgets printsupport quickcontrols2 quickdialogs2 dbus network testlib
CONFIG += testcase c++17
TEMPLATE = app
TARGET = tst_omascribe

INCLUDEPATH += ../src
SOURCES += \
    tst_omascribe.cpp \
    ../src/backend.cpp \
    ../src/controltransport.cpp \
    ../src/editorsession.cpp \
    ../src/markdownhighlighter.cpp \
    ../src/portalfilepicker.cpp \
    ../src/runtimeprofile.cpp \
    ../src/translator.cpp
HEADERS += \
    ../src/appversion.h \
    ../src/backend.h \
    ../src/controltransport.h \
    ../src/editorsession.h \
    ../src/markdownhighlighter.h \
    ../src/portalfilepicker.h \
    ../src/runtimeprofile.h \
    ../src/translator.h
RESOURCES += ../src/resources.qrc
