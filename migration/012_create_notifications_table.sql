-- Migration: Create notifications table for persistent notifications
-- This table will store all notifications permanently instead of generating them dynamically

-- Create notifications table
CREATE TABLE IF NOT EXISTS notifications (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    recipient_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    sender_id UUID REFERENCES auth.users(id) ON DELETE CASCADE,
    type VARCHAR(50) NOT NULL CHECK (type IN ('review', 'follow', 'follow_request', 'follow_accepted', 'like', 'comment', 'mention')),
    title VARCHAR(255) NOT NULL,
    message TEXT NOT NULL,
    data JSONB DEFAULT '{}',
    read BOOLEAN DEFAULT FALSE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- Create indexes for better performance
CREATE INDEX IF NOT EXISTS idx_notifications_recipient_id ON notifications(recipient_id);
CREATE INDEX IF NOT EXISTS idx_notifications_sender_id ON notifications(sender_id);
CREATE INDEX IF NOT EXISTS idx_notifications_type ON notifications(type);
CREATE INDEX IF NOT EXISTS idx_notifications_read ON notifications(read);
CREATE INDEX IF NOT EXISTS idx_notifications_created_at ON notifications(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_notifications_recipient_read ON notifications(recipient_id, read);

-- Create updated_at trigger
CREATE OR REPLACE FUNCTION update_notifications_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trigger_update_notifications_updated_at
    BEFORE UPDATE ON notifications
    FOR EACH ROW
    EXECUTE FUNCTION update_notifications_updated_at();

-- Enable RLS (Row Level Security)
ALTER TABLE notifications ENABLE ROW LEVEL SECURITY;

-- Create RLS policies
-- Users can only see notifications where they are the recipient
CREATE POLICY "Users can view their own notifications" ON notifications
    FOR SELECT USING (auth.uid() = recipient_id);

-- Users can update their own notifications (mark as read/unread)
CREATE POLICY "Users can update their own notifications" ON notifications
    FOR UPDATE USING (auth.uid() = recipient_id);

-- System can insert notifications for any user (for triggers and API calls)
CREATE POLICY "System can insert notifications" ON notifications
    FOR INSERT WITH CHECK (true);

-- Users can delete their own notifications
CREATE POLICY "Users can delete their own notifications" ON notifications
    FOR DELETE USING (auth.uid() = recipient_id);

-- Create function to create a notification
CREATE OR REPLACE FUNCTION create_notification(
    p_recipient_id UUID,
    p_sender_id UUID,
    p_type VARCHAR(50),
    p_title VARCHAR(255),
    p_message TEXT,
    p_data JSONB DEFAULT '{}'
)
RETURNS UUID AS $$
DECLARE
    notification_id UUID;
BEGIN
    -- Don't create notification if sender and recipient are the same
    IF p_sender_id = p_recipient_id THEN
        RETURN NULL;
    END IF;
    
    -- Insert the notification
    INSERT INTO notifications (recipient_id, sender_id, type, title, message, data)
    VALUES (p_recipient_id, p_sender_id, p_type, p_title, p_message, p_data)
    RETURNING id INTO notification_id;
    
    RETURN notification_id;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Create trigger function for new reviews
CREATE OR REPLACE FUNCTION notify_restaurant_owner_on_review()
RETURNS TRIGGER AS $$
DECLARE
    restaurant_owner_id UUID;
    restaurant_name TEXT;
    reviewer_name TEXT;
BEGIN
    -- Get restaurant owner and name
    SELECT r.owner_id, r.name INTO restaurant_owner_id, restaurant_name
    FROM restaurants r
    WHERE r.id = NEW.restaurant_id;
    
    -- Get reviewer name
    SELECT COALESCE(p.full_name, p.username) INTO reviewer_name
    FROM profiles p
    WHERE p.user_id = NEW.user_id;
    
    -- Create notification for restaurant owner
    IF restaurant_owner_id IS NOT NULL AND restaurant_owner_id != NEW.user_id THEN
        PERFORM create_notification(
            restaurant_owner_id,
            NEW.user_id,
            'review',
            'New Review',
            reviewer_name || ' left a ' || NEW.rating || '-star review on ' || restaurant_name,
            jsonb_build_object(
                'review_id', NEW.id,
                'restaurant_id', NEW.restaurant_id,
                'restaurant_name', restaurant_name,
                'rating', NEW.rating,
                'comment', NEW.comment
            )
        );
    END IF;
    
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Create trigger for new reviews
DROP TRIGGER IF EXISTS trigger_notify_on_review ON reviews;
CREATE TRIGGER trigger_notify_on_review
    AFTER INSERT ON reviews
    FOR EACH ROW
    EXECUTE FUNCTION notify_restaurant_owner_on_review();

-- Create trigger function for follow requests
CREATE OR REPLACE FUNCTION notify_on_follow_request()
RETURNS TRIGGER AS $$
DECLARE
    follower_name TEXT;
BEGIN
    -- Only notify on new follow requests (status = 'pending')
    IF NEW.status = 'pending' THEN
        -- Get follower name
        SELECT COALESCE(p.full_name, p.username) INTO follower_name
        FROM profiles p
        WHERE p.user_id = NEW.follower_user_id;
        
        -- Create notification for the user being followed
        PERFORM create_notification(
            NEW.followed_user_id,
            NEW.follower_user_id,
            'follow_request',
            'New Follow Request',
            follower_name || ' wants to follow you',
            jsonb_build_object(
                'follow_id', NEW.id,
                'follower_id', NEW.follower_user_id
            )
        );
    END IF;
    
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Create trigger for follow requests
DROP TRIGGER IF EXISTS trigger_notify_on_follow_request ON follows;
CREATE TRIGGER trigger_notify_on_follow_request
    AFTER INSERT ON follows
    FOR EACH ROW
    EXECUTE FUNCTION notify_on_follow_request();

-- Create trigger function for accepted follows
CREATE OR REPLACE FUNCTION notify_on_follow_accepted()
RETURNS TRIGGER AS $$
DECLARE
    followed_user_name TEXT;
BEGIN
    -- Only notify when status changes from pending to accepted
    IF OLD.status = 'pending' AND NEW.status = 'accepted' THEN
        -- Get followed user name
        SELECT COALESCE(p.full_name, p.username) INTO followed_user_name
        FROM profiles p
        WHERE p.user_id = NEW.followed_user_id;
        
        -- Create notification for the follower
        PERFORM create_notification(
            NEW.follower_user_id,
            NEW.followed_user_id,
            'follow_accepted',
            'Follow Request Accepted',
            followed_user_name || ' accepted your follow request',
            jsonb_build_object(
                'follow_id', NEW.id,
                'followed_user_id', NEW.followed_user_id
            )
        );
    END IF;
    
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Create trigger for accepted follows
DROP TRIGGER IF EXISTS trigger_notify_on_follow_accepted ON follows;
CREATE TRIGGER trigger_notify_on_follow_accepted
    AFTER UPDATE ON follows
    FOR EACH ROW
    EXECUTE FUNCTION notify_on_follow_accepted();

-- Create function to mark notification as read
CREATE OR REPLACE FUNCTION mark_notification_read(notification_id UUID)
RETURNS BOOLEAN AS $$
BEGIN
    UPDATE notifications 
    SET read = TRUE, updated_at = NOW()
    WHERE id = notification_id AND recipient_id = auth.uid();
    
    RETURN FOUND;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Create function to mark all notifications as read for a user
CREATE OR REPLACE FUNCTION mark_all_notifications_read()
RETURNS INTEGER AS $$
DECLARE
    updated_count INTEGER;
BEGIN
    UPDATE notifications 
    SET read = TRUE, updated_at = NOW()
    WHERE recipient_id = auth.uid() AND read = FALSE;
    
    GET DIAGNOSTICS updated_count = ROW_COUNT;
    RETURN updated_count;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Create function to get unread notification count
CREATE OR REPLACE FUNCTION get_unread_notification_count()
RETURNS INTEGER AS $$
DECLARE
    unread_count INTEGER;
BEGIN
    SELECT COUNT(*) INTO unread_count
    FROM notifications
    WHERE recipient_id = auth.uid() AND read = FALSE;
    
    RETURN unread_count;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Create function to clean up old notifications (older than 30 days)
CREATE OR REPLACE FUNCTION cleanup_old_notifications()
RETURNS INTEGER AS $$
DECLARE
    deleted_count INTEGER;
BEGIN
    DELETE FROM notifications
    WHERE created_at < NOW() - INTERVAL '30 days';
    
    GET DIAGNOSTICS deleted_count = ROW_COUNT;
    RETURN deleted_count;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Grant necessary permissions
GRANT SELECT, INSERT, UPDATE, DELETE ON notifications TO authenticated;
GRANT EXECUTE ON FUNCTION create_notification TO authenticated;
GRANT EXECUTE ON FUNCTION mark_notification_read TO authenticated;
GRANT EXECUTE ON FUNCTION mark_all_notifications_read TO authenticated;
GRANT EXECUTE ON FUNCTION get_unread_notification_count TO authenticated;