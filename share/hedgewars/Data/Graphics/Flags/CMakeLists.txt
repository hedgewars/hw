file(GLOB FlagTemplates CONFIGURE_DEPENDS *.png)

install(FILES
    ${FlagTemplates}
    DESTINATION ${SHAREPATH}Data/Graphics/Flags)
