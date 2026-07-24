#define _GNU_SOURCE

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct pam_handle pam_handle_t;

struct pam_message {
    int msg_style;
    const char *msg;
};

struct pam_response {
    char *resp;
    int resp_retcode;
};

struct pam_conv {
    int (*conv)(int, const struct pam_message **, struct pam_response **,
                void *);
    void *appdata_ptr;
};

extern int pam_start(const char *, const char *, const struct pam_conv *,
                     pam_handle_t **);
extern int pam_authenticate(pam_handle_t *, int);
extern int pam_end(pam_handle_t *, int);
extern const char *pam_strerror(pam_handle_t *, int);

enum {
    PAM_SUCCESS = 0,
    PAM_BUF_ERR = 5,
    PAM_CONV_ERR = 19,
    PAM_PROMPT_ECHO_OFF = 1,
    PAM_PROMPT_ECHO_ON = 2,
    PAM_ERROR_MSG = 3,
    PAM_TEXT_INFO = 4,
};

static int conversation(int count, const struct pam_message **messages,
                        struct pam_response **responses, void *data)
{
    struct pam_response *result;
    const char *secret = data;

    result = calloc((size_t) count, sizeof(*result));
    if (result == NULL)
        return PAM_BUF_ERR;

    for (int i = 0; i < count; ++i) {
        switch (messages[i]->msg_style) {
        case PAM_PROMPT_ECHO_OFF:
        case PAM_PROMPT_ECHO_ON:
            result[i].resp = strdup(secret);
            if (result[i].resp == NULL) {
                for (int j = 0; j < i; ++j) {
                    if (result[j].resp != NULL) {
                        explicit_bzero(result[j].resp,
                                       strlen(result[j].resp));
                        free(result[j].resp);
                    }
                }
                free(result);
                return PAM_BUF_ERR;
            }
            break;
        case PAM_ERROR_MSG:
        case PAM_TEXT_INFO:
            break;
        default:
            free(result);
            return PAM_CONV_ERR;
        }
    }

    *responses = result;
    return PAM_SUCCESS;
}

int main(int argc, char **argv)
{
    pam_handle_t *handle = NULL;
    struct pam_conv conv;
    char *secret = NULL;
    size_t secret_size = 0;
    ssize_t secret_length;
    int result;

    if (argc != 3) {
        fprintf(stderr, "usage: %s SERVICE USER\n", argv[0]);
        return 64;
    }

    secret_length = getline(&secret, &secret_size, stdin);
    if (secret_length < 0) {
        fputs("Could not read authentication token.\n", stderr);
        return 65;
    }

    while (secret_length > 0 &&
           (secret[secret_length - 1] == '\n' ||
            secret[secret_length - 1] == '\r')) {
        secret[--secret_length] = '\0';
    }

    conv.conv = conversation;
    conv.appdata_ptr = secret;

    result = pam_start(argv[1], argv[2], &conv, &handle);
    if (result == PAM_SUCCESS)
        result = pam_authenticate(handle, 0);

    if (result != PAM_SUCCESS) {
        fprintf(stderr, "PAM authentication failed: %s\n",
                handle == NULL ? "PAM initialization failed"
                               : pam_strerror(handle, result));
    }

    if (handle != NULL)
        pam_end(handle, result);

    explicit_bzero(secret, secret_size);
    free(secret);
    return result == PAM_SUCCESS ? 0 : 1;
}
