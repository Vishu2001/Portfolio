package dev.vishal.portfolio.notification;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.kafka.annotation.KafkaListener;
import org.springframework.mail.SimpleMailMessage;
import org.springframework.mail.javamail.JavaMailSender;
import org.springframework.stereotype.Component;

import dev.vishal.portfolio.contact.event.ContactEvents;
import dev.vishal.portfolio.contact.event.ContactReceivedEvent;

/**
 * Kafka consumer: one email to the site owner per new contact message.
 *
 * If sending throws, the error handler in KafkaConfig retries a few times and then moves
 * the event to the dead-letter topic, so one bad message never blocks the ones behind it.
 * It lives in its own package: it could later move to a separate service unchanged,
 * because it only depends on the event, not on the contact code.
 */
@Component
@ConditionalOnProperty(name = "app.kafka.enabled", havingValue = "true")
public class ContactNotificationListener {

    private static final Logger log = LoggerFactory.getLogger(ContactNotificationListener.class);

    private final JavaMailSender mail;
    private final String to;
    private final String from;

    public ContactNotificationListener(
            JavaMailSender mail,
            @Value("${app.notification.to}") String to,
            @Value("${app.notification.from}") String from) {
        this.mail = mail;
        this.to = to;
        this.from = from;
    }

    @KafkaListener(topics = ContactEvents.TOPIC, groupId = "${app.notification.group-id}")
    public void onContactReceived(ContactReceivedEvent event) {
        SimpleMailMessage email = new SimpleMailMessage();
        email.setFrom(from);
        email.setTo(to);
        email.setReplyTo(event.email()); // hitting "Reply" answers the visitor directly
        email.setSubject("New portfolio message from " + event.name());
        email.setText("""
                %s <%s> wrote:

                %s

                --
                Message id: %s
                Received:   %s
                """.formatted(event.name(), event.email(), event.message(), event.id(), event.receivedAt()));

        mail.send(email);
        log.info("Sent notification email for contact message {}", event.id());
    }
}
